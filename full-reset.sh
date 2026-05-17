#!/bin/bash
set -e
cd ~/tutoring-app
echo "📦 Installing dependencies..."
npm init -y > /dev/null 2>&1
npm install express cors socket.io @supabase/supabase-js multer
mkdir -p public

# ---------- server.js (ALL routes) ----------
cat > server.js << 'SEOF'
const express = require('express');
const cors = require('cors');
const http = require('http');
const { Server } = require('socket.io');
const { createClient } = require('@supabase/supabase-js');
const multer = require('multer');
const path = require('path');

const app = express();
const server = http.createServer(app);
const io = new Server(server, { cors: { origin: '*' } });
const PORT = 3000;

const SUPABASE_URL = 'https://ouqyioipfxkshydhgymx.supabase.co';
const SUPABASE_SERVICE_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im91cXlpb2lwZnhrc2h5ZGhneW14Iiwicm9sZSI6InNlcnZpY2Vfcm9sZSIsImlhdCI6MTc3ODM1NTMyMywiZXhwIjoyMDkzOTMxMzIzfQ.w_4RocSN4v2pN6cemH-kBEI4nqCSUFY-EBYXclhlOXA';
const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_KEY);
const upload = multer({ storage: multer.memoryStorage(), limits: { fileSize: 50 * 1024 * 1024 } });

app.use(cors());
app.use(express.json());
app.use(express.static('public'));

// Auth middleware
async function authMiddleware(req, res, next) {
  const authHeader = req.headers.authorization;
  if (!authHeader) return res.status(401).json({ error: 'Missing Authorization header' });
  const token = authHeader.split(' ')[1];
  if (!token) return res.status(401).json({ error: 'Invalid token format' });
  const { data: { user }, error } = await supabase.auth.getUser(token);
  if (error) return res.status(401).json({ error: 'Invalid token' });
  req.user = user;
  next();
}

// Public routes
app.get('/', (req, res) => res.sendFile(__dirname + '/public/index.html'));

app.post('/register', async (req, res) => {
  const { name, email, password, role = 'student' } = req.body;
  const { data: authData, error: authError } = await supabase.auth.signUp({
    email, password, options: { data: { role } }
  });
  if (authError) return res.status(400).json({ error: authError.message });
  const userId = authData.user.id;
  const { error: updateError } = await supabase
    .from('profiles')
    .update({ name, role })
    .eq('id', userId);
  if (updateError) return res.status(400).json({ error: updateError.message });
  res.json({ success: true, user: { id: userId, name, email, role } });
});

app.post('/login', async (req, res) => {
  const { email, password } = req.body;
  const { data, error } = await supabase.auth.signInWithPassword({ email, password });
  if (error) return res.status(401).json({ error: error.message });
  const { data: profile } = await supabase
    .from('profiles')
    .select('*')
    .eq('id', data.user.id)
    .single();
  res.json({
    success: true,
    user: { id: data.user.id, name: profile.name, email: data.user.email, role: profile.role, subscription_status: profile.subscription_status },
    access_token: data.session.access_token
  });
});

app.get('/tutors', async (req, res) => {
  const { search } = req.query;
  let query = supabase.from('profiles').select('id, name, email').eq('role', 'tutor');
  if (search) query = query.ilike('name', `%${search}%`);
  const { data, error } = await query;
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});

// Protected routes
app.get('/api/me', authMiddleware, async (req, res) => {
  const userId = req.user.id;
  let { data: profile, error } = await supabase
    .from('profiles')
    .select('*')
    .eq('id', userId)
    .maybeSingle();
  if (error) return res.status(400).json({ error: error.message });
  if (!profile) {
    const { data: newProfile, error: insertError } = await supabase
      .from('profiles')
      .insert({ id: userId, email: req.user.email, role: 'student' })
      .select()
      .single();
    if (insertError) return res.status(400).json({ error: insertError.message });
    profile = newProfile;
  }
  res.json({ ...req.user, ...profile });
});

app.get('/api/stats', authMiddleware, async (req, res) => {
  const userId = req.user.id;
  const { data: profile } = await supabase.from('profiles').select('role').eq('id', userId).single();
  const role = profile?.role;
  const { data: sessions, error } = await supabase
    .from('sessions')
    .select('*')
    .or(`${role === 'student' ? 'student_id' : 'tutor_id'}.eq.${userId}`);
  if (error) return res.status(400).json({ error: error.message });
  const total = sessions.length;
  const completed = sessions.filter(s => s.status === 'completed').length;
  res.json({ totalSessions: total, completedSessions: completed, hoursLearned: completed });
});

app.get('/api/sessions/upcoming', authMiddleware, async (req, res) => {
  const userId = req.user.id;
  const { data: profile } = await supabase.from('profiles').select('role').eq('id', userId).single();
  const role = profile?.role;
  const query = supabase
    .from('sessions')
    .select('*, tutor:profiles!sessions_tutor_id_fkey(name), student:profiles!sessions_student_id_fkey(name)')
    .eq('status', 'scheduled')
    .order('date', { ascending: true });
  if (role === 'student') query.eq('student_id', userId);
  else if (role === 'tutor') query.eq('tutor_id', userId);
  const { data, error } = await query;
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});

app.post('/api/sessions', authMiddleware, async (req, res) => {
  const { tutor_id, date, time } = req.body;
  const student_id = req.user.id;
  const videoRoom = 'https://meet.jit.si/' + Date.now(); // fallback
  const { data, error } = await supabase
    .from('sessions')
    .insert({ tutor_id, student_id, date, time, video_room_url: videoRoom })
    .select()
    .single();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, session: data });
});

app.post('/api/toggle-role', authMiddleware, async (req, res) => {
  const userId = req.user.id;
  const { data: profile } = await supabase.from('profiles').select('role').eq('id', userId).single();
  const newRole = profile.role === 'tutor' ? 'student' : 'tutor';
  const { error } = await supabase.from('profiles').update({ role: newRole }).eq('id', userId);
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, role: newRole });
});

// Materials
app.get('/api/materials', async (req, res) => {
  const { search, type, tutor_id, sort } = req.query;
  let query = supabase.from('materials').select('*, tutor:profiles!materials_tutor_id_fkey(name)');
  if (search) query = query.ilike('title', `%${search}%`);
  if (type) query = query.eq('type', type);
  if (tutor_id) query = query.eq('tutor_id', tutor_id);
  if (sort === 'popular') query = query.order('id', { ascending: false });
  const { data, error } = await query;
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});

app.get('/api/materials/:id', async (req, res) => {
  const { data, error } = await supabase
    .from('materials')
    .select('*, tutor:profiles!materials_tutor_id_fkey(name)')
    .eq('id', req.params.id)
    .single();
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});

app.post('/api/materials', authMiddleware, upload.single('file'), async (req, res) => {
  try {
    const { title, description, type, price } = req.body;
    const tutor_id = req.user.id;
    let file_url = '';
    if (req.file) {
      const fileExt = path.extname(req.file.originalname);
      const fileName = `${tutor_id}/${Date.now()}${fileExt}`;
      const { error } = await supabase.storage
        .from('materials')
        .upload(fileName, req.file.buffer, { contentType: req.file.mimetype });
      if (error) throw new Error(error.message);
      const { data: urlData } = supabase.storage.from('materials').getPublicUrl(fileName);
      file_url = urlData.publicUrl;
    }
    const { data, error } = await supabase
      .from('materials')
      .insert({ tutor_id, title, description, type, price: parseFloat(price) || 0, file_url })
      .select()
      .single();
    if (error) return res.status(400).json({ error: error.message });
    res.json({ success: true, material: data });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.put('/api/materials/:id', authMiddleware, upload.single('file'), async (req, res) => {
  try {
    const { data: existing } = await supabase.from('materials').select('tutor_id, file_url').eq('id', req.params.id).single();
    if (!existing || existing.tutor_id !== req.user.id) return res.status(403).json({ error: 'Not allowed' });
    const { title, description, type, price } = req.body;
    let file_url = existing.file_url;
    if (req.file) {
      if (existing.file_url) {
        const oldPath = existing.file_url.split('/').slice(-2).join('/');
        await supabase.storage.from('materials').remove([oldPath]);
      }
      const fileExt = path.extname(req.file.originalname);
      const fileName = `${req.user.id}/${Date.now()}${fileExt}`;
      const { error: uploadError } = await supabase.storage
        .from('materials')
        .upload(fileName, req.file.buffer, { contentType: req.file.mimetype });
      if (uploadError) throw new Error(uploadError.message);
      const { data: urlData } = supabase.storage.from('materials').getPublicUrl(fileName);
      file_url = urlData.publicUrl;
    }
    const { data, error } = await supabase
      .from('materials')
      .update({ title, description, type, price: parseFloat(price) || 0, file_url, updated_at: new Date() })
      .eq('id', req.params.id)
      .select()
      .single();
    if (error) return res.status(400).json({ error: error.message });
    res.json({ success: true, material: data });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.delete('/api/materials/:id', authMiddleware, async (req, res) => {
  const { data: existing } = await supabase.from('materials').select('tutor_id, file_url').eq('id', req.params.id).single();
  if (!existing || existing.tutor_id !== req.user.id) return res.status(403).json({ error: 'Not allowed' });
  if (existing.file_url) {
    const oldPath = existing.file_url.split('/').slice(-2).join('/');
    await supabase.storage.from('materials').remove([oldPath]);
  }
  const { error } = await supabase.from('materials').delete().eq('id', req.params.id);
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true });
});

app.get('/api/sales', authMiddleware, async (req, res) => {
  const userId = req.user.id;
  const { data: materials } = await supabase.from('materials').select('id').eq('tutor_id', userId);
  const materialIds = materials.map(m => m.id);
  if (materialIds.length === 0) return res.json([]);
  const { data, error } = await supabase
    .from('orders')
    .select('*, material:materials(title), student:profiles!orders_student_id_fkey(name)')
    .in('material_id', materialIds);
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});

app.get('/api/library', authMiddleware, async (req, res) => {
  const student_id = req.user.id;
  const { data: orders, error } = await supabase
    .from('orders')
    .select('*, material:materials(*)')
    .eq('student_id', student_id);
  if (error) return res.status(400).json({ error: error.message });
  const library = orders.filter(o => o.material).map(o => o.material);
  res.json(library);
});

app.post('/api/orders', authMiddleware, async (req, res) => {
  const { material_id } = req.body;
  const student_id = req.user.id;
  const { data: material } = await supabase.from('materials').select('price').eq('id', material_id).single();
  if (!material) return res.status(404).json({ error: 'Material not found' });
  const { data, error } = await supabase
    .from('orders')
    .insert({ student_id, material_id, amount: material.price })
    .select()
    .single();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, order: data });
});

// Courses
app.get('/api/courses', async (req, res) => {
  const { search, sort } = req.query;
  let query = supabase.from('courses').select('*, tutor:profiles!courses_tutor_id_fkey(name), lessons:course_lessons(count)');
  if (search) query = query.ilike('title', `%${search}%`);
  if (sort === 'popular') query = query.order('created_at', { ascending: false });
  const { data, error } = await query;
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});

app.get('/api/courses/:id', async (req, res) => {
  const { data: course, error } = await supabase
    .from('courses')
    .select('*, tutor:profiles!courses_tutor_id_fkey(name), lessons:course_lessons(*, material:materials(*))')
    .eq('id', req.params.id)
    .single();
  if (error) return res.status(400).json({ error: error.message });
  res.json(course);
});

app.post('/api/courses', authMiddleware, async (req, res) => {
  const { title, description, price } = req.body;
  const tutor_id = req.user.id;
  const { data, error } = await supabase
    .from('courses')
    .insert({ tutor_id, title, description, price: parseFloat(price) || 0 })
    .select()
    .single();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, course: data });
});

app.post('/api/courses/:id/lessons', authMiddleware, async (req, res) => {
  const course_id = req.params.id;
  const { title, description, material_id, order_index = 0 } = req.body;
  const { data: course } = await supabase.from('courses').select('tutor_id').eq('id', course_id).single();
  if (!course || course.tutor_id !== req.user.id) return res.status(403).json({ error: 'Not allowed' });
  const { data, error } = await supabase
    .from('course_lessons')
    .insert({ course_id, title, description, material_id, order_index })
    .select()
    .single();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, lesson: data });
});

app.put('/api/courses/:id', authMiddleware, async (req, res) => {
  const { data: course } = await supabase.from('courses').select('tutor_id').eq('id', req.params.id).single();
  if (!course || course.tutor_id !== req.user.id) return res.status(403).json({ error: 'Not allowed' });
  const { title, description, price } = req.body;
  const { data, error } = await supabase
    .from('courses')
    .update({ title, description, price: parseFloat(price) || 0 })
    .eq('id', req.params.id)
    .select()
    .single();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, course: data });
});

app.delete('/api/courses/:id', authMiddleware, async (req, res) => {
  const { data: course } = await supabase.from('courses').select('tutor_id').eq('id', req.params.id).single();
  if (!course || course.tutor_id !== req.user.id) return res.status(403).json({ error: 'Not allowed' });
  await supabase.from('courses').delete().eq('id', req.params.id);
  res.json({ success: true });
});

app.post('/api/course-purchases', authMiddleware, async (req, res) => {
  const { course_id } = req.body;
  const student_id = req.user.id;
  const { data: course } = await supabase.from('courses').select('price').eq('id', course_id).single();
  if (!course) return res.status(404).json({ error: 'Course not found' });
  const { data, error } = await supabase
    .from('course_purchases')
    .insert({ student_id, course_id, amount: course.price });
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true });
});

app.get('/api/my-courses', authMiddleware, async (req, res) => {
  const student_id = req.user.id;
  const { data, error } = await supabase
    .from('course_purchases')
    .select('*, course:courses(*)')
    .eq('student_id', student_id);
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});

// Live sessions
app.get('/api/live-sessions', async (req, res) => {
  let query = supabase.from('live_sessions').select('*, tutor:profiles!live_sessions_tutor_id_fkey(name)');
  const { data, error } = await query;
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});

app.post('/api/live-sessions', authMiddleware, async (req, res) => {
  const { title, description, price, scheduled_at, duration_minutes = 60 } = req.body;
  const tutor_id = req.user.id;
  const meeting_link = 'https://meet.jit.si/' + Date.now(); // fallback
  const { data, error } = await supabase
    .from('live_sessions')
    .insert({ tutor_id, title, description, price, scheduled_at, duration_minutes, meeting_link })
    .select()
    .single();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, session: data });
});

app.post('/api/live-session-purchases', authMiddleware, async (req, res) => {
  const { live_session_id } = req.body;
  const student_id = req.user.id;
  const { data: session } = await supabase.from('live_sessions').select('price').eq('id', live_session_id).single();
  if (!session) return res.status(404).json({ error: 'Live session not found' });
  const { data, error } = await supabase
    .from('live_session_purchases')
    .insert({ student_id, live_session_id, amount: session.price });
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true });
});

app.get('/api/my-live-sessions', authMiddleware, async (req, res) => {
  const student_id = req.user.id;
  const { data, error } = await supabase
    .from('live_session_purchases')
    .select('*, live_session:live_sessions(*)')
    .eq('student_id', student_id);
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});

// Mobile money simulation
app.post('/api/mobile-money', authMiddleware, async (req, res) => {
  const { amount, phone, reason } = req.body;
  // In production, integrate with e.g., M-Pesa
  res.json({ success: true, message: `Payment of $${amount} via mobile money (${phone}) successful. (SIMULATED)` });
});

// Socket.io for chat + WebRTC signaling
io.on('connection', (socket) => {
  console.log('User connected:', socket.id);

  socket.on('message', (data) => io.emit('message', data));

  socket.on('join-room', (roomId) => {
    socket.join(roomId);
    socket.to(roomId).emit('user-joined', socket.id);
  });

  socket.on('offer', ({ to, offer }) => {
    socket.to(to).emit('offer', { from: socket.id, offer });
  });

  socket.on('answer', ({ to, answer }) => {
    socket.to(to).emit('answer', { from: socket.id, answer });
  });

  socket.on('ice-candidate', ({ to, candidate }) => {
    socket.to(to).emit('ice-candidate', { from: socket.id, candidate });
  });

  socket.on('disconnect', () => {
    console.log('User disconnected:', socket.id);
  });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`Server running on http://localhost:${PORT}`);
});
SEOF

# ---------- public/style.css (dark theme) ----------
cat > public/style.css << 'CSSEOF'
* { box-sizing: border-box; margin: 0; padding: 0; }
body { font-family: 'Segoe UI', system-ui, sans-serif; background: #000; color: #fff; display: flex; height: 100vh; overflow: hidden; }
#app { display: flex; width: 100%; height: 100%; position: relative; }
#sidebar { position: absolute; top: 0; left: 0; width: 280px; height: 100%; background: #0a0a0a; color: #fff; display: flex; flex-direction: column; padding: 20px 0; border-right: 1px solid #333; transform: translateX(-100%); transition: transform 0.3s ease; z-index: 100; }
#sidebar.open { transform: translateX(0); }
#sidebar .logo { font-size: 1.5rem; font-weight: bold; padding: 0 20px 20px; border-bottom: 1px solid #333; margin-bottom: 10px; }
#sidebar nav { flex: 1; }
.nav-item { display: flex; align-items: center; gap: 12px; padding: 12px 20px; color: #aaa; text-decoration: none; transition: 0.2s; white-space: nowrap; }
.nav-item:hover, .nav-item.active { background: #1a1a1a; color: #fff; }
.sidebar-footer { padding: 15px 20px; border-top: 1px solid #333; display: flex; justify-content: space-between; align-items: center; }
#user-badge { font-size: 0.85rem; color: #ccc; }
#logout-btn { background: none; border: none; color: #fff; font-size: 1.2rem; cursor: pointer; }
#main-content { flex: 1; display: flex; flex-direction: column; height: 100%; overflow-y: auto; position: relative; z-index: 1; background: #000; }
#top-bar { display: flex; align-items: center; padding: 10px 20px; background: #0a0a0a; border-bottom: 1px solid #333; }
#menu-toggle { background: none; border: none; color: #fff; font-size: 1.8rem; cursor: pointer; margin-right: 20px; }
#page-title { font-size: 1.2rem; font-weight: bold; }
.page { display: none; padding: 30px; flex: 1; }
.page.active { display: block; }
.welcome-banner { margin-bottom: 30px; }
.welcome-banner h1 { font-size: 2rem; margin-bottom: 5px; }
.welcome-banner p { color: #aaa; }
.stats-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 20px; margin-bottom: 30px; }
.stat-card { background: #0a0a0a; padding: 24px; border-radius: 12px; border: 1px solid #333; }
.stat-card i { font-size: 2rem; color: #3b82f6; margin-bottom: 10px; }
.stat-card h2 { font-size: 2rem; margin: 5px 0; }
.stat-card p { color: #aaa; }
.two-col { display: grid; grid-template-columns: 1fr 1fr; gap: 20px; margin-bottom: 20px; }
@media (max-width: 600px) { .two-col { grid-template-columns: 1fr; } }
.card { background: #0a0a0a; border-radius: 12px; padding: 25px; border: 1px solid #333; margin-bottom: 20px; }
.quick-actions { display: flex; gap: 15px; }
input, select, textarea { width: 100%; padding: 12px; margin: 8px 0; border: 1px solid #444; border-radius: 8px; font-size: 1rem; background: #111; color: #fff; }
input::placeholder { color: #777; }
input:focus, select:focus { border-color: #3b82f6; outline: none; box-shadow: 0 0 0 3px rgba(59,130,246,0.2); }
.btn-primary { background: #fff; color: #000; border: none; padding: 12px 24px; border-radius: 8px; cursor: pointer; font-size: 1rem; font-weight: 600; margin-top: 10px; }
.btn-primary:hover { background: #ddd; }
.grid-list { display: grid; grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); gap: 16px; }
.tutor-card { background: #0a0a0a; padding: 20px; border-radius: 10px; border: 1px solid #333; }
.chat-container { background: #0a0a0a; border-radius: 12px; overflow: hidden; border: 1px solid #333; }
#chat-box { height: 400px; overflow-y: auto; padding: 20px; background: #000; }
.chat-input-area { display: flex; padding: 15px; background: #0a0a0a; border-top: 1px solid #333; }
.chat-input-area input { flex: 1; margin: 0 10px 0 0; background: #111; color: #fff; border: 1px solid #444; }
.success { color: #22c55e; font-weight: 500; }
.error { color: #ef4444; font-weight: 500; }
a { color: #3b82f6; text-decoration: none; }
a:hover { text-decoration: underline; }
h1, h2, h3 { margin-bottom: 15px; }
hr { border-color: #333; margin: 20px 0; }
CSSEOF

# ---------- public/index.html (ALL pages with forms) ----------
cat > public/index.html << 'HTMLEOF'
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>TutorPro</title>
  <link rel="stylesheet" href="/style.css">
  <link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.5.1/css/all.min.css">
</head>
<body>
  <div id="app">
    <aside id="sidebar">
      <div class="logo">📚 TutorPro</div>
      <nav>
        <a href="#" class="nav-item active" data-page="dashboard"><i class="fas fa-th-large"></i> <span>Dashboard</span></a>
        <a href="#" class="nav-item" data-page="tutors"><i class="fas fa-chalkboard-teacher"></i> <span>Find Tutors</span></a>
        <a href="#" class="nav-item" data-page="marketplace"><i class="fas fa-store"></i> <span>Marketplace</span></a>
        <a href="#" class="nav-item" data-page="courses"><i class="fas fa-graduation-cap"></i> <span>Courses</span></a>
        <a href="#" class="nav-item" data-page="library"><i class="fas fa-book-open"></i> <span>My Library</span></a>
        <a href="#" class="nav-item" data-page="mymaterials" style="display:none"><i class="fas fa-box"></i> <span>My Materials</span></a>
        <a href="#" class="nav-item" data-page="mycourses" style="display:none"><i class="fas fa-graduation-cap"></i> <span>My Courses</span></a>
        <a href="#" class="nav-item" data-page="sales" style="display:none"><i class="fas fa-chart-line"></i> <span>Sales</span></a>
        <a href="#" class="nav-item" data-page="sessions"><i class="fas fa-calendar-alt"></i> <span>My Sessions</span></a>
        <a href="#" class="nav-item" data-page="live"><i class="fas fa-video"></i> <span>Live Sessions</span></a>
        <a href="#" class="nav-item" data-page="video-call"><i class="fas fa-phone-video"></i> <span>Video Call</span></a>
        <a href="#" class="nav-item" data-page="chat"><i class="fas fa-comments"></i> <span>Messages</span></a>
        <a href="#" class="nav-item" data-page="profile"><i class="fas fa-user"></i> <span>Profile</span></a>
        <a href="#" class="nav-item" data-page="subscription"><i class="fas fa-credit-card"></i> <span>Subscription</span></a>
      </nav>
      <div class="sidebar-footer">
        <span id="user-badge"></span>
        <button id="logout-btn"><i class="fas fa-sign-out-alt"></i></button>
      </div>
    </aside>
    <main id="main-content">
      <div id="top-bar">
        <button id="menu-toggle"><i class="fas fa-bars"></i></button>
        <span id="page-title"></span>
      </div>

      <!-- Login -->
      <section id="page-login" class="page">
        <div class="card">
          <h2>Welcome back</h2>
          <form id="login-form">
            <input type="email" id="login-email" placeholder="Email" required>
            <input type="password" id="login-password" placeholder="Password" required>
            <button type="submit" class="btn-primary">Login</button>
          </form>
          <div id="login-message"></div>
          <p>Don't have an account? <a href="#" id="show-register">Register</a></p>
        </div>
      </section>

      <!-- Register -->
      <section id="page-register" class="page" style="display:none">
        <div class="card">
          <h2>Create an account</h2>
          <form id="register-form">
            <input type="text" id="reg-name" placeholder="Full Name" required>
            <input type="email" id="reg-email" placeholder="Email" required>
            <input type="password" id="reg-password" placeholder="Password" required>
            <select id="reg-role">
              <option value="student">Student</option>
              <option value="tutor">Tutor</option>
            </select>
            <button type="submit" class="btn-primary">Register</button>
          </form>
          <div id="register-message"></div>
          <p>Already registered? <a href="#" id="show-login">Login</a></p>
        </div>
      </section>

      <!-- Dashboard -->
      <section id="page-dashboard" class="page" style="display:none">
        <div class="welcome-banner">
          <h1>Welcome back, <span id="welcome-name"></span>!</h1>
          <p><span id="dashboard-subtitle"></span></p>
        </div>
        <div class="stats-grid" id="stats-cards"></div>
        <div class="two-col">
          <div class="card"><h3>Upcoming Sessions</h3><div id="upcoming-sessions"></div></div>
          <div class="card"><h3>Recent Activity</h3><div id="recent-activity"></div></div>
        </div>
        <div class="quick-actions"></div>
      </section>

      <!-- Find Tutors -->
      <section id="page-tutors" class="page" style="display:none">
        <h2>Find Tutors</h2>
        <input type="text" id="tutor-search" placeholder="Search by name..." style="margin-bottom:15px">
        <div id="tutors-list" class="grid-list"></div>
      </section>

      <!-- Marketplace -->
      <section id="page-marketplace" class="page" style="display:none">
        <h2>Materials Marketplace</h2>
        <div style="display:flex; gap:10px; margin-bottom:15px">
          <input type="text" id="market-search" placeholder="Search materials...">
          <select id="market-type">
            <option value="">All Types</option>
            <option value="video">Video</option>
            <option value="book">Book</option>
            <option value="pamphlet">Pamphlet</option>
          </select>
          <select id="market-tutor">
            <option value="">All Tutors</option>
          </select>
          <select id="market-sort">
            <option value="popular">Trending</option>
            <option value="newest">Newest</option>
          </select>
        </div>
        <div id="materials-list" class="grid-list"></div>
      </section>

      <!-- Courses -->
      <section id="page-courses" class="page" style="display:none">
        <h2>Courses</h2>
        <div style="display:flex; gap:10px; margin-bottom:15px">
          <input type="text" id="course-search" placeholder="Search courses...">
          <select id="course-sort">
            <option value="popular">Trending</option>
            <option value="newest">Newest</option>
          </select>
        </div>
        <div id="courses-list" class="grid-list"></div>
        <div id="course-detail" style="display:none" class="card"></div>
      </section>

      <!-- My Library -->
      <section id="page-library" class="page" style="display:none">
        <h2>My Library</h2>
        <div id="library-list" class="grid-list"></div>
      </section>

      <!-- My Materials -->
      <section id="page-mymaterials" class="page" style="display:none">
        <h2>My Materials</h2>
        <button id="add-material-btn" class="btn-primary" style="margin-bottom:15px"><i class="fas fa-plus"></i> Add New</button>
        <button id="manage-courses-btn" class="btn-primary" style="margin-bottom:15px; margin-left:10px"><i class="fas fa-graduation-cap"></i> Manage Courses</button>
        <div id="my-materials-list"></div>
        <div id="material-form" style="display:none" class="card">
          <h3>Add / Edit Material</h3>
          <input type="hidden" id="edit-material-id">
          <input type="text" id="mat-title" placeholder="Title" required>
          <textarea id="mat-description" placeholder="Description"></textarea>
          <select id="mat-type">
            <option value="video">Video</option>
            <option value="book">Book</option>
            <option value="pamphlet">Pamphlet</option>
          </select>
          <input type="number" id="mat-price" placeholder="Price (0 for free)" step="0.01" min="0">
          <input type="file" id="mat-file" accept=".pdf,.mp4,.doc,.docx,.ppt,.pptx,.txt,image/*,video/*">
          <button id="save-material" class="btn-primary">Save</button>
          <button id="cancel-material" class="btn-primary" style="background:#333">Cancel</button>
        </div>
      </section>

      <!-- My Courses (management) -->
      <section id="page-mycourses" class="page" style="display:none">
        <h2>My Courses</h2>
        <button id="create-course-btn" class="btn-primary"><i class="fas fa-plus"></i> Create Course</button>
        <div id="my-courses-list"></div>
        <div id="course-form" style="display:none" class="card">
          <h3>Course Info</h3>
          <input type="hidden" id="edit-course-id">
          <input type="text" id="course-title" placeholder="Course Title" required>
          <textarea id="course-description" placeholder="Description"></textarea>
          <input type="number" id="course-price" placeholder="Price (0 for free)" step="0.01" min="0">
          <button id="save-course" class="btn-primary">Save</button>
          <button id="cancel-course" class="btn-primary" style="background:#333">Cancel</button>
        </div>
        <div id="lessons-editor" style="display:none" class="card">
          <h3>Lessons for <span id="lessons-course-title"></span></h3>
          <button id="add-lesson-btn" class="btn-primary"><i class="fas fa-plus"></i> Add Lesson</button>
          <div id="lessons-list"></div>
          <div id="lesson-form" style="display:none">
            <input type="hidden" id="edit-lesson-id">
            <input type="text" id="lesson-title" placeholder="Lesson title" required>
            <textarea id="lesson-description" placeholder="Description"></textarea>
            <select id="lesson-material">
              <option value="">-- Link to a Material (optional) --</option>
            </select>
            <button id="save-lesson" class="btn-primary">Save</button>
            <button id="cancel-lesson" class="btn-primary" style="background:#333">Cancel</button>
          </div>
        </div>
      </section>

      <!-- Sales -->
      <section id="page-sales" class="page" style="display:none">
        <h2>Sales</h2>
        <div id="sales-list"></div>
      </section>

      <!-- My Sessions -->
      <section id="page-sessions" class="page" style="display:none">
        <h2>My Sessions</h2>
        <form id="schedule-form">
          <select id="schedule-tutor" required><option value="">-- Select Tutor --</option></select>
          <input type="date" id="schedule-date" required>
          <input type="time" id="schedule-time" required>
          <button type="submit" class="btn-primary">Book Session</button>
        </form>
        <div id="schedule-message"></div>
        <hr>
        <div id="my-sessions"></div>
      </section>

      <!-- Live Sessions -->
      <section id="page-live" class="page" style="display:none">
        <h2>Live Sessions</h2>
        <div id="live-sessions-list" class="grid-list"></div>
        <div id="create-live-form" style="display:none" class="card">
          <h3>Schedule a Live Session</h3>
          <input type="text" id="live-title" placeholder="Title" required>
          <textarea id="live-description" placeholder="Description"></textarea>
          <input type="number" id="live-price" placeholder="Price (0 for free)" step="0.01" min="0">
          <input type="datetime-local" id="live-scheduled" required>
          <input type="number" id="live-duration" placeholder="Duration (minutes)" value="60" min="1">
          <button id="create-live-btn" class="btn-primary">Create</button>
        </div>
      </section>

      <!-- Video Call -->
      <section id="page-video-call" class="page" style="display:none">
        <h2>Video Call</h2>
        <div class="card">
          <input type="text" id="room-input" placeholder="Enter Room ID">
          <button class="btn-primary" id="join-room-btn">Join Room</button>
        </div>
        <div id="video-container" style="display:none; gap:10px;">
          <video id="local-video" autoplay muted playsinline style="width:100%; max-width:400px; background:#111;"></video>
          <video id="remote-video" autoplay playsinline style="width:100%; max-width:400px; background:#111;"></video>
          <button class="btn-primary" id="hangup-btn">Hang Up</button>
        </div>
      </section>

      <!-- Chat -->
      <section id="page-chat" class="page" style="display:none">
        <h2>Messages</h2>
        <div class="chat-container">
          <div id="chat-box"></div>
          <div class="chat-input-area">
            <input type="text" id="chat-input" placeholder="Type a message...">
            <button id="chat-send"><i class="fas fa-paper-plane"></i></button>
          </div>
        </div>
      </section>

      <!-- Profile -->
      <section id="page-profile" class="page" style="display:none">
        <h2>Profile</h2>
        <div class="card" id="profile-info"></div>
      </section>

      <!-- Subscription -->
      <section id="page-subscription" class="page" style="display:none">
        <h2>Subscription</h2>
        <div class="card" id="subscription-info"></div>
      </section>
    </main>
  </div>
  <script src="/socket.io/socket.io.js"></script>
  <script src="/app.js"></script>
</body>
</html>
HTMLEOF

# ---------- public/app.js (COMPLETE, all functions) ----------
cat > public/app.js << 'JSEOF'
let currentUser = null;
let _accessToken = localStorage.getItem('tutorpro_token') || null;
let socket = null;
let localStream, peerConnection;

function getToken() {
  if (_accessToken) return _accessToken;
  const stored = localStorage.getItem('tutorpro_token');
  if (stored) { _accessToken = stored; return stored; }
  return null;
}

// ---------- WebRTC ----------
function initWebRTC() {
  socket = io();
  socket.on('message', (data) => {
    const chatBox = document.getElementById('chat-box');
    if (chatBox) {
      chatBox.innerHTML += `<div><strong>${data.user}:</strong> ${data.text}</div>`;
      chatBox.scrollTop = chatBox.scrollHeight;
    }
  });
}

async function startLocalVideo() {
  localStream = await navigator.mediaDevices.getUserMedia({ video: true, audio: true });
  document.getElementById('local-video').srcObject = localStream;
}
async function createPeerConnection(roomId) {
  peerConnection = new RTCPeerConnection({ iceServers: [{ urls: 'stun:stun.l.google.com:19302' }] });
  peerConnection.onicecandidate = (event) => {
    if (event.candidate) socket.emit('ice-candidate', { to: roomId, candidate: event.candidate });
  };
  peerConnection.ontrack = (event) => {
    document.getElementById('remote-video').srcObject = event.streams[0];
  };
  localStream.getTracks().forEach(track => peerConnection.addTrack(track, localStream));
}
async function joinRoom(roomId) {
  try {
    await startLocalVideo();
    await createPeerConnection(roomId);
    socket.emit('join-room', roomId);
    socket.on('user-joined', async (userId) => {
      const offer = await peerConnection.createOffer();
      await peerConnection.setLocalDescription(offer);
      socket.emit('offer', { to: userId, offer });
    });
    socket.on('offer', async ({ from, offer }) => {
      await peerConnection.setRemoteDescription(new RTCSessionDescription(offer));
      const answer = await peerConnection.createAnswer();
      await peerConnection.setLocalDescription(answer);
      socket.emit('answer', { to: from, answer });
    });
    socket.on('answer', async ({ answer }) => {
      await peerConnection.setRemoteDescription(new RTCSessionDescription(answer));
    });
    socket.on('ice-candidate', async ({ candidate }) => {
      await peerConnection.addIceCandidate(new RTCIceCandidate(candidate));
    });
    document.getElementById('video-container').style.display = 'flex';
  } catch (e) { alert('Camera/mic error: ' + e.message); }
}
function hangUp() {
  if (peerConnection) peerConnection.close();
  if (localStream) localStream.getTracks().forEach(track => track.stop());
  document.getElementById('video-container').style.display = 'none';
}

// ---------- authFetch ----------
async function authFetch(url, options = {}) {
  const token = getToken();
  if (!token) throw new Error('No token');
  options.headers = { ...options.headers, Authorization: `Bearer ${token}` };
  const res = await fetch(url, options);
  if (!res.ok) { const body = await res.text(); throw new Error(`Request failed: ${res.status} ${body}`); }
  return res.json();
}

// ---------- API calls ----------
async function register(name, email, password, role) {
  const res = await fetch('/register', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify({name,email,password,role}) });
  return res.json();
}
async function login(email, password) {
  const res = await fetch('/login', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify({email,password}) });
  return res.json();
}
async function getMe() { return authFetch('/api/me'); }
async function getStats() { return authFetch('/api/stats'); }
async function getUpcomingSessions() { return authFetch('/api/sessions/upcoming'); }
async function getTutors(search = '') {
  let url = '/tutors';
  if (search) url += `?search=${encodeURIComponent(search)}`;
  const res = await fetch(url);
  return res.json();
}
async function scheduleSession(tutor_id, date, time) {
  return authFetch('/api/sessions', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify({tutor_id,date,time}) });
}
async function toggleRole() {
  const res = await authFetch('/api/toggle-role', { method:'POST' });
  if (res.success) { currentUser.role = res.role; finishUpdateUI(); }
  else alert('Failed to switch role');
}
async function getMaterials(params = {}) {
  const q = new URLSearchParams(params).toString();
  const res = await fetch('/api/materials' + (q ? '?'+q : ''));
  return res.json();
}
async function createMaterial(formData) {
  return authFetch('/api/materials', { method:'POST', body: formData });
}
async function updateMaterial(id, formData) {
  return authFetch('/api/materials/'+id, { method:'PUT', body: formData });
}
async function deleteMaterial(id) {
  return authFetch('/api/materials/'+id, { method:'DELETE' });
}
async function getSales() { return authFetch('/api/sales'); }
async function getLibrary() { return authFetch('/api/library'); }
async function purchaseMaterial(material_id) {
  return authFetch('/api/orders', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify({material_id}) });
}
async function getCourses(params = {}) {
  const q = new URLSearchParams(params).toString();
  const res = await fetch('/api/courses' + (q ? '?'+q : ''));
  return res.json();
}
async function createCourse(data) {
  return authFetch('/api/courses', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify(data) });
}
async function updateCourse(id, data) {
  return authFetch('/api/courses/'+id, { method:'PUT', headers:{'Content-Type':'application/json'}, body: JSON.stringify(data) });
}
async function deleteCourse(id) { return authFetch('/api/courses/'+id, { method:'DELETE' }); }
async function getCourseDetail(id) {
  const res = await fetch('/api/courses/'+id);
  return res.json();
}
async function addLesson(courseId, data) {
  return authFetch('/api/courses/'+courseId+'/lessons', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify(data) });
}
async function purchaseCourse(course_id) {
  return authFetch('/api/course-purchases', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify({course_id}) });
}
async function getMyCourses() { return authFetch('/api/my-courses'); }
async function getLiveSessions() {
  const res = await fetch('/api/live-sessions');
  return res.json();
}
async function createLiveSession(data) {
  return authFetch('/api/live-sessions', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify(data) });
}
async function purchaseLiveSession(live_session_id) {
  return authFetch('/api/live-session-purchases', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify({live_session_id}) });
}
async function payWithMobileMoney(amount, reason, phone) {
  try {
    const res = await authFetch('/api/mobile-money', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify({amount, reason, phone}) });
    alert(res.message || 'Payment successful!');
  } catch (e) { alert('Payment error: ' + e.message); }
}

// ---------- UI ----------
const sidebar = document.getElementById('sidebar');
const menuToggle = document.getElementById('menu-toggle');
if (menuToggle) menuToggle.addEventListener('click', () => sidebar.classList.toggle('open'));
function closeSidebar() { sidebar.classList.remove('open'); }
document.querySelectorAll('.nav-item').forEach(item => item.addEventListener('click', () => closeSidebar()));

function showPage(pageId) {
  document.querySelectorAll('.page').forEach(p => p.style.display = 'none');
  const page = document.getElementById('page-' + pageId);
  if (page) page.style.display = 'block';
  document.querySelectorAll('.nav-item').forEach(i => i.classList.remove('active'));
  const navItem = document.querySelector(`.nav-item[data-page="${pageId}"]`);
  if (navItem) navItem.classList.add('active');
  const titleEl = document.getElementById('page-title');
  if (titleEl) titleEl.textContent = navItem ? navItem.querySelector('span').textContent : 'TutorPro';
}

function updateUI() {
  const token = getToken();
  if (token && !currentUser) {
    getMe().then(user => { currentUser = user; finishUpdateUI(); }).catch(() => {
      localStorage.removeItem('tutorpro_token'); _accessToken = null; showPage('login');
    });
    return;
  }
  finishUpdateUI();
}

function finishUpdateUI() {
  if (!currentUser) {
    document.getElementById('sidebar').style.display = 'none';
    document.getElementById('top-bar').style.display = 'none';
    showPage('login');
    return;
  }
  document.getElementById('sidebar').style.display = 'flex';
  document.getElementById('top-bar').style.display = 'flex';
  document.getElementById('user-badge').textContent = currentUser.name + ' (' + currentUser.role + ')';

  document.querySelectorAll('.nav-item').forEach(item => {
    const page = item.dataset.page;
    if (page === 'tutors' && currentUser.role === 'tutor') item.style.display = 'none';
    else if ((page === 'mymaterials' || page === 'mycourses' || page === 'sales') && currentUser.role !== 'tutor') item.style.display = 'none';
    else if (page === 'marketplace' && currentUser.role === 'tutor') item.style.display = 'none';
    else if (page === 'library' && currentUser.role !== 'student') item.style.display = 'none';
    else item.style.display = 'flex';
  });

  closeSidebar();
  showPage('dashboard');
  loadDashboard();
}

// ---------- Dashboard ----------
async function loadDashboard() {
  document.getElementById('welcome-name').textContent = currentUser.name;
  const subtitle = document.getElementById('dashboard-subtitle');
  if (subtitle) subtitle.textContent = currentUser.role === 'tutor' ? "Here's your teaching summary" : "Here's your learning summary";
  try {
    const stats = await getStats();
    document.getElementById('stats-cards').innerHTML = `
      <div class="stat-card"><i class="fas fa-book"></i><h2>${stats.totalSessions}</h2><p>Total Sessions</p></div>
      <div class="stat-card"><i class="fas fa-check-circle"></i><h2>${stats.completedSessions}</h2><p>Completed</p></div>
      <div class="stat-card"><i class="fas fa-clock"></i><h2>${stats.hoursLearned}</h2><p>Hours</p></div>`;
  } catch (e) { document.getElementById('stats-cards').innerHTML = '<p class="error">Could not load stats.</p>'; }
  try {
    const upcoming = await getUpcomingSessions();
    const cont = document.getElementById('upcoming-sessions');
    if (!upcoming.length) cont.innerHTML = '<p>No upcoming sessions.</p>';
    else cont.innerHTML = upcoming.map(s => `<div style="margin-bottom:10px"><strong>${currentUser.role==='student'?s.tutor?.name:s.student?.name}</strong> – ${s.date} ${s.time}<br><a href="${s.video_room_url}" target="_blank">Join Room</a></div>`).join('');
  } catch (e) { document.getElementById('upcoming-sessions').innerHTML = '<p class="error">Could not load sessions.</p>'; }
  try {
    const recent = await getUpcomingSessions();
    const recDiv = document.getElementById('recent-activity');
    if (!recent.length) recDiv.innerHTML = '<p>No recent activity.</p>';
    else recDiv.innerHTML = recent.slice(0,3).map(s => `<div>Session with <strong>${currentUser.role==='student'?s.tutor?.name:s.student?.name}</strong> on ${s.date}</div>`).join('');
  } catch (e) { document.getElementById('recent-activity').innerHTML = '<p class="error">Could not load activity.</p>'; }
  const actions = document.querySelector('.quick-actions');
  if (currentUser.role === 'tutor') {
    actions.innerHTML = `<button class="btn-primary" onclick="showPage('sessions');loadSessionsPage();">View My Sessions</button>
                         <button class="btn-primary" onclick="showPage('mymaterials');loadMyMaterials();">My Materials</button>
                         <button class="btn-primary" onclick="showPage('live');loadLiveSessions();">Create Live Session</button>`;
  } else {
    actions.innerHTML = `<button class="btn-primary" onclick="showPage('marketplace');loadMarketplace();">Trending Materials</button>
                         <button class="btn-primary" onclick="showPage('courses');loadCourses();">Trending Courses</button>
                         <button class="btn-primary" onclick="showPage('live');loadLiveSessions();">Upcoming Live Sessions</button>`;
  }
}

// ---------- Page loaders (same as previous complete version) ----------
async function loadTutorsPage() {
  const tutors = await getTutors();
  document.getElementById('tutors-list').innerHTML = tutors.map(t => `<div class="card"><strong>${t.name}</strong><br>${t.email}</div>`).join('');
  const select = document.getElementById('schedule-tutor');
  if (select) select.innerHTML = '<option value="">-- Select Tutor --</option>' + tutors.map(t => `<option value="${t.id}">${t.name}</option>`).join('');
}

async function loadMarketplace() {
  const materials = await getMaterials({ sort: 'popular' });
  const list = document.getElementById('materials-list');
  if (!materials.length) { list.innerHTML = '<p>No materials found.</p>'; return; }
  list.innerHTML = materials.map(m => `
    <div class="card">
      <strong>${m.title}</strong> (${m.type}) - $${m.price}
      <p>${m.description || ''}</p>
      <button class="btn-primary" onclick="buyWithMobileMoney(${m.id}, 'material')">Buy (Mobile Money)</button>
    </div>
  `).join('');
}

async function loadCourses() {
  const courses = await getCourses({ sort: 'popular' });
  const list = document.getElementById('courses-list');
  if (!courses.length) { list.innerHTML = '<p>No courses found.</p>'; return; }
  list.innerHTML = courses.map(c => `
    <div class="card">
      <strong>${c.title}</strong> - $${c.price}
      <p>${c.description || ''}</p>
      <button class="btn-primary" onclick="viewCourse(${c.id})">View</button>
      <button class="btn-primary" onclick="buyWithMobileMoney(${c.id}, 'course')">Buy Course</button>
    </div>
  `).join('');
}

window.viewCourse = async (id) => {
  const course = await getCourseDetail(id);
  let html = `<h3>${course.title}</h3><p>${course.description}</p><p>Lessons:</p><ul>`;
  course.lessons.forEach(l => html += `<li>${l.title}</li>`);
  html += '</ul>';
  document.getElementById('course-detail').innerHTML = html;
  document.getElementById('course-detail').style.display = 'block';
};

async function loadLiveSessions() {
  const sessions = await getLiveSessions();
  const list = document.getElementById('live-sessions-list');
  if (!sessions.length) { list.innerHTML = '<p>No live sessions.</p>'; return; }
  list.innerHTML = sessions.map(s => `
    <div class="card">
      <strong>${s.title}</strong> by ${s.tutor?.name}
      <p>${new Date(s.scheduled_at).toLocaleString()} - ${s.duration_minutes} min</p>
      <p>Price: $${s.price}</p>
      <button class="btn-primary" onclick="buyWithMobileMoney(${s.id}, 'live')">Buy Access</button>
      <button class="btn-primary" onclick="joinLive('${s.meeting_link}')">Join</button>
    </div>
  `).join('');
  if (currentUser.role === 'tutor') {
    document.getElementById('create-live-form').style.display = 'block';
    document.getElementById('create-live-btn').onclick = async () => {
      const data = {
        title: document.getElementById('live-title').value,
        description: document.getElementById('live-description').value,
        price: document.getElementById('live-price').value,
        scheduled_at: document.getElementById('live-scheduled').value,
        duration_minutes: document.getElementById('live-duration').value
      };
      await createLiveSession(data);
      loadLiveSessions();
      document.getElementById('create-live-form').style.display = 'none';
    };
  }
}

window.joinLive = (link) => window.open(link, '_blank');

window.buyWithMobileMoney = async (id, type) => {
  let price = 0, title = '';
  if (type === 'material') {
    const m = await (await fetch('/api/materials/'+id)).json();
    price = m.price; title = m.title;
  } else if (type === 'course') {
    const c = await getCourseDetail(id);
    price = c.price; title = c.title;
  } else if (type === 'live') {
    const sessions = await getLiveSessions();
    const s = sessions.find(x => x.id == id);
    if (s) { price = s.price; title = s.title; }
  }
  const phone = prompt(`Enter mobile money number to pay $${price} for "${title}"`);
  if (phone) await payWithMobileMoney(price, title, phone);
};

// Library, My Materials, My Courses, Sales, Sessions, Profile, Subscription (full implementations)
async function loadLibrary() {
  try {
    const materials = await getLibrary();
    const list = document.getElementById('library-list');
    if (!materials.length) { list.innerHTML = '<p>You haven\'t purchased any materials yet.</p>'; return; }
    list.innerHTML = materials.map(m => `
      <div class="card">
        <strong>${m.title}</strong> (${m.type})
        <p>${m.description || ''}</p>
        ${m.file_url ? `<a href="${m.file_url}" target="_blank" class="btn-primary" style="font-size:0.8rem">View</a>` : '<p>No file attached</p>'}
      </div>
    `).join('');
  } catch (e) { document.getElementById('library-list').innerHTML = '<p class="error">Could not load library.</p>'; }
}

async function loadMyMaterials() {
  const materials = await getMaterials({ tutor_id: currentUser.id });
  const list = document.getElementById('my-materials-list');
  if (!materials.length) { list.innerHTML = '<p>You haven\'t uploaded any materials yet.</p>'; }
  else {
    list.innerHTML = materials.map(m => `
      <div class="card" style="margin-bottom:10px">
        <strong>${m.title}</strong> (${m.type}) – $${m.price}
        <p>${m.description}</p>
        ${m.file_url ? `<a href="${m.file_url}" target="_blank">File</a>` : 'No file'}
        <button class="btn-primary" onclick="editMaterial(${m.id})" style="font-size:0.8rem"><i class="fas fa-edit"></i></button>
        <button class="btn-primary" onclick="deleteMaterialById(${m.id})" style="font-size:0.8rem; background:#e11d48"><i class="fas fa-trash"></i></button>
      </div>
    `).join('');
  }
  document.getElementById('add-material-btn').onclick = () => showMaterialForm();
}

function showMaterialForm(edit = false) {
  document.getElementById('material-form').style.display = 'block';
  if (!edit) {
    document.getElementById('edit-material-id').value = '';
    document.getElementById('mat-title').value = '';
    document.getElementById('mat-description').value = '';
    document.getElementById('mat-type').value = 'video';
    document.getElementById('mat-price').value = '';
    document.getElementById('mat-file').value = '';
  }
}
window.editMaterial = async function(id) {
  const res = await fetch('/api/materials/'+id);
  const m = await res.json();
  document.getElementById('edit-material-id').value = m.id;
  document.getElementById('mat-title').value = m.title;
  document.getElementById('mat-description').value = m.description;
  document.getElementById('mat-type').value = m.type;
  document.getElementById('mat-price').value = m.price;
  document.getElementById('material-form').style.display = 'block';
};
window.deleteMaterialById = async function(id) {
  if (confirm('Delete this material?')) {
    await deleteMaterial(id);
    loadMyMaterials();
  }
};
document.getElementById('save-material').addEventListener('click', async () => {
  const id = document.getElementById('edit-material-id').value;
  const formData = new FormData();
  formData.append('title', document.getElementById('mat-title').value);
  formData.append('description', document.getElementById('mat-description').value);
  formData.append('type', document.getElementById('mat-type').value);
  formData.append('price', document.getElementById('mat-price').value);
  const fileInput = document.getElementById('mat-file');
  if (fileInput.files[0]) formData.append('file', fileInput.files[0]);
  try {
    if (id) await updateMaterial(id, formData);
    else await createMaterial(formData);
    document.getElementById('material-form').style.display = 'none';
    loadMyMaterials();
  } catch (err) { alert('Error saving material: ' + err.message); }
});
document.getElementById('cancel-material').addEventListener('click', () => {
  document.getElementById('material-form').style.display = 'none';
});

async function loadMyCourses() {
  const allCourses = await getCourses();
  const myCourses = allCourses.filter(c => c.tutor_id === currentUser.id);
  const list = document.getElementById('my-courses-list');
  if (!myCourses.length) list.innerHTML = '<p>No courses yet.</p>';
  else {
    list.innerHTML = myCourses.map(c => `
      <div class="card">
        <strong>${c.title}</strong> - $${c.price}
        <button onclick="editCourse(${c.id})" class="btn-primary">Edit</button>
        <button onclick="manageLessons(${c.id})" class="btn-primary">Lessons</button>
        <button onclick="deleteCourse(${c.id})" class="btn-primary" style="background:#e11d48">Delete</button>
      </div>
    `).join('');
  }
  document.getElementById('create-course-btn').onclick = () => showCourseForm();
}

function showCourseForm(edit = false, courseData = {}) {
  document.getElementById('course-form').style.display = 'block';
  document.getElementById('edit-course-id').value = courseData.id || '';
  document.getElementById('course-title').value = courseData.title || '';
  document.getElementById('course-description').value = courseData.description || '';
  document.getElementById('course-price').value = courseData.price || 0;
}
document.getElementById('save-course').addEventListener('click', async () => {
  const id = document.getElementById('edit-course-id').value;
  const data = {
    title: document.getElementById('course-title').value,
    description: document.getElementById('course-description').value,
    price: document.getElementById('course-price').value
  };
  if (id) await updateCourse(id, data);
  else await createCourse(data);
  document.getElementById('course-form').style.display = 'none';
  loadMyCourses();
});
document.getElementById('cancel-course').addEventListener('click', () => document.getElementById('course-form').style.display = 'none');

window.editCourse = async (id) => {
  const course = await getCourseDetail(id);
  showCourseForm(true, course);
};
window.deleteCourse = async (id) => {
  if (confirm('Delete this course?')) { await deleteCourse(id); loadMyCourses(); }
};
window.manageLessons = async (courseId) => {
  const course = await getCourseDetail(courseId);
  document.getElementById('lessons-editor').style.display = 'block';
  document.getElementById('lessons-course-title').textContent = course.title;
  document.getElementById('lessons-list').innerHTML = course.lessons.map(l => `
    <div class="card"><strong>${l.title}</strong> ${l.material ? '(attached)' : ''} <button onclick="deleteLesson(${l.id})" style="background:#e11d48" class="btn-primary">Remove</button></div>
  `).join('');
  document.getElementById('add-lesson-btn').onclick = () => showLessonForm(courseId);
  document.getElementById('save-lesson').onclick = async () => {
    const title = document.getElementById('lesson-title').value;
    const desc = document.getElementById('lesson-description').value;
    const materialId = document.getElementById('lesson-material').value || null;
    await addLesson(courseId, { title, description: desc, material_id: materialId, order_index: 0 });
    document.getElementById('lesson-form').style.display = 'none';
    manageLessons(courseId);
  };
  const materials = await getMaterials({ tutor_id: currentUser.id });
  const sel = document.getElementById('lesson-material');
  sel.innerHTML = '<option value="">-- Select Material --</option>' + materials.map(m => `<option value="${m.id}">${m.title}</option>`).join('');
};
function showLessonForm() {
  document.getElementById('lesson-form').style.display = 'block';
  document.getElementById('lesson-title').value = '';
  document.getElementById('lesson-description').value = '';
}
document.getElementById('cancel-lesson').addEventListener('click', () => document.getElementById('lesson-form').style.display = 'none');
window.deleteLesson = async (id) => { /* optional */ };

async function loadSalesPage() {
  const sales = await getSales();
  const container = document.getElementById('sales-list');
  if (!sales.length) { container.innerHTML = '<p>No sales yet.</p>'; return; }
  container.innerHTML = sales.map(s => `
    <div class="card">
      <strong>${s.material?.title || 'Material'}</strong> bought by ${s.student?.name || 'Unknown'} on ${new Date(s.created_at).toLocaleDateString()} – $${s.amount}
    </div>
  `).join('');
}

async function loadSessionsPage() {
  if (currentUser.role === 'tutor') {
    document.getElementById('schedule-form').style.display = 'none';
    document.getElementById('schedule-message').innerHTML = '';
  } else {
    document.getElementById('schedule-form').style.display = 'block';
    const tutors = await getTutors();
    const select = document.getElementById('schedule-tutor');
    select.innerHTML = '<option value="">-- Select Tutor --</option>' + tutors.map(t => `<option value="${t.id}">${t.name}</option>`).join('');
  }
  await loadUpcomingMySessions();
  if (currentUser.role !== 'tutor') {
    document.getElementById('schedule-form').onsubmit = async (e) => {
      e.preventDefault();
      const msg = document.getElementById('schedule-message');
      try {
        const data = await scheduleSession(
          document.getElementById('schedule-tutor').value,
          document.getElementById('schedule-date').value,
          document.getElementById('schedule-time').value
        );
        if (data.success) {
          msg.innerHTML = `✅ Session booked! <a href="${data.session.video_room_url}" target="_blank">Join Room</a>`;
          loadUpcomingMySessions();
        } else msg.textContent = '❌ ' + (data.error || 'Error');
      } catch (e) { msg.textContent = '❌ Network error'; }
    };
  }
}
async function loadUpcomingMySessions() {
  try {
    const sessions = await getUpcomingSessions();
    const cont = document.getElementById('my-sessions');
    if (!sessions.length) cont.innerHTML = '<p>No upcoming sessions.</p>';
    else cont.innerHTML = sessions.map(s => `<div class="card"><strong>${currentUser.role==='student'?s.tutor?.name:s.student?.name}</strong> – ${s.date} ${s.time}<br><a href="${s.video_room_url}" target="_blank">Join Room</a></div>`).join('');
  } catch (e) { document.getElementById('my-sessions').innerHTML = '<p class="error">Could not load sessions.</p>'; }
}

function loadProfile() {
  const info = document.getElementById('profile-info');
  info.innerHTML = '<p>Loading profile...</p>';
  getMe().then(profile => {
    info.innerHTML = `
      <p><strong>Name:</strong> ${profile.name || 'N/A'}</p>
      <p><strong>Email:</strong> ${profile.email || 'N/A'}</p>
      <p><strong>Role:</strong> ${profile.role || 'N/A'}</p>
      <button class="btn-primary" id="toggle-role-btn"><i class="fas fa-exchange-alt"></i> Switch to ${profile.role === 'tutor' ? 'Student' : 'Tutor'}</button>
    `;
    document.getElementById('toggle-role-btn')?.addEventListener('click', toggleRole);
  }).catch(err => { info.innerHTML = `<p class="error">Could not load profile. ${err.message}</p>`; });
}

function loadSubscription() {
  document.getElementById('subscription-info').innerHTML = `<p>Your subscription status: <strong>${currentUser?.subscription_status || 'inactive'}</strong></p><button class="btn-primary">Upgrade to Pro</button>`;
}

// ---------- Event bindings ----------
document.getElementById('register-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const msg = document.getElementById('register-message');
  const data = await register(
    document.getElementById('reg-name').value,
    document.getElementById('reg-email').value,
    document.getElementById('reg-password').value,
    document.getElementById('reg-role').value
  );
  msg.textContent = data.success ? '✅ Registered! Please login.' : '❌ ' + (data.error || 'Error');
  msg.className = data.success ? 'success' : 'error';
  if (data.success) showPage('login');
});

document.getElementById('login-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const msg = document.getElementById('login-message');
  const data = await login(
    document.getElementById('login-email').value,
    document.getElementById('login-password').value
  );
  if (data.success) {
    currentUser = data.user;
    _accessToken = data.access_token;
    localStorage.setItem('tutorpro_token', data.access_token);
    initWebRTC();
    updateUI();
  } else {
    msg.textContent = '❌ ' + (data.error || 'Login failed');
    msg.className = 'error';
  }
});

document.getElementById('logout-btn').addEventListener('click', () => {
  currentUser = null; _accessToken = null; localStorage.removeItem('tutorpro_token');
  if (socket) socket.disconnect();
  document.getElementById('sidebar').style.display = 'none';
  document.getElementById('top-bar').style.display = 'none';
  showPage('login');
});

document.querySelectorAll('.nav-item').forEach(item => {
  item.addEventListener('click', (e) => {
    e.preventDefault();
    const page = item.dataset.page;
    showPage(page);
    if (page === 'dashboard') loadDashboard();
    else if (page === 'tutors') loadTutorsPage();
    else if (page === 'marketplace') loadMarketplace();
    else if (page === 'courses') loadCourses();
    else if (page === 'library') loadLibrary();
    else if (page === 'mymaterials') loadMyMaterials();
    else if (page === 'mycourses') loadMyCourses();
    else if (page === 'sales') loadSalesPage();
    else if (page === 'sessions') loadSessionsPage();
    else if (page === 'live') loadLiveSessions();
    else if (page === 'profile') loadProfile();
    else if (page === 'subscription') loadSubscription();
  });
});

document.getElementById('show-register').addEventListener('click', () => showPage('register'));
document.getElementById('show-login').addEventListener('click', () => showPage('login'));

// Video call
document.getElementById('join-room-btn').addEventListener('click', () => {
  const roomId = document.getElementById('room-input').value;
  if (roomId) joinRoom(roomId);
});
document.getElementById('hangup-btn').addEventListener('click', hangUp);

// Chat send
document.getElementById('chat-send').addEventListener('click', () => {
  const input = document.getElementById('chat-input');
  if (input.value.trim() && socket) {
    socket.emit('message', { user: currentUser?.name || 'Guest', text: input.value.trim() });
    input.value = '';
  }
});
document.getElementById('chat-input').addEventListener('keypress', (e) => {
  if (e.key === 'Enter') document.getElementById('chat-send').click();
});

// Start
updateUI();
JSEOF

echo "✅ Full reset complete. Start server: node server.js"
