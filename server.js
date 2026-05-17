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
const upload = multer({ storage: multer.memoryStorage(), limits: { fileSize: 20 * 1024 * 1024 * 1024 } });
app.use(cors());
app.use(express.json());
app.use(express.static('public'));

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

app.get('/', (req, res) => res.sendFile(__dirname + '/public/index.html'));
app.post('/register', async (req, res) => {
  const { name, email, password, role = 'student' } = req.body;
  const { data: authData, error: authError } = await supabase.auth.signUp({ email, password, options: { data: { role } } });
  if (authError) return res.status(400).json({ error: authError.message });
  const userId = authData.user.id;
  const { error: updateError } = await supabase.from('profiles').update({ name, role }).eq('id', userId);
  if (updateError) return res.status(400).json({ error: updateError.message });
  res.json({ success: true, user: { id: userId, name, email, role } });
});
app.post('/login', async (req, res) => {
  const { email, password } = req.body;
  const { data, error } = await supabase.auth.signInWithPassword({ email, password });
  if (error) return res.status(401).json({ error: error.message });
  const { data: profile } = await supabase.from('profiles').select('*').eq('id', data.user.id).single();
  res.json({ success: true, user: { id: data.user.id, name: profile.name, email: data.user.email, role: profile.role, subscription_status: profile.subscription_status }, access_token: data.session.access_token });
});
app.get('/tutors', async (req, res) => {
  const { search } = req.query;
  let query = supabase.from('profiles').select('id, name, email, avatar_url').eq('role', 'tutor');
  if (search) query = query.ilike('name', '%' + search + '%');
  const { data, error } = await query;
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});
app.get('/api/me', authMiddleware, async (req, res) => {
  const userId = req.user.id;
  let { data: profile, error } = await supabase.from('profiles').select('*').eq('id', userId).maybeSingle();
  if (error) return res.status(400).json({ error: error.message });
  if (!profile) {
    const { data: newProfile, error: insertError } = await supabase.from('profiles').insert({ id: userId, email: req.user.email, role: 'student' }).select().single();
    if (insertError) return res.status(400).json({ error: insertError.message });
    profile = newProfile;
  }
  res.json({ ...req.user, ...profile });
});
app.get('/api/stats', authMiddleware, async (req, res) => {
  const userId = req.user.id;
  const { data: profile } = await supabase.from('profiles').select('role').eq('id', userId).single();
  const role = profile?.role;
  const { data: sessions, error } = await supabase.from('sessions').select('*').or(role === 'student' ? 'student_id.eq.' + userId : 'tutor_id.eq.' + userId);
  if (error) return res.status(400).json({ error: error.message });
  const total = sessions.length;
  const completed = sessions.filter(s => s.status === 'completed').length;
  res.json({ totalSessions: total, completedSessions: completed, hoursLearned: completed });
});
app.get('/api/sessions/upcoming', authMiddleware, async (req, res) => {
  const userId = req.user.id;
  const { data: profile } = await supabase.from('profiles').select('role').eq('id', userId).single();
  const role = profile?.role;
  const query = supabase.from('sessions').select('*, tutor:profiles!sessions_tutor_id_fkey(name,avatar_url), student:profiles!sessions_student_id_fkey(name,avatar_url)').eq('status', 'scheduled').order('date', { ascending: true });
  if (role === 'student') query.eq('student_id', userId);
  else if (role === 'tutor') query.eq('tutor_id', userId);
  const { data, error } = await query;
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});
app.post('/api/sessions', authMiddleware, async (req, res) => {
  const { tutor_id, date, time } = req.body;
  const student_id = req.user.id;
  const videoRoom = 'session-' + Date.now() + '-' + Math.random().toString(36).substr(2, 9);
  const { data, error } = await supabase.from('sessions').insert({ tutor_id, student_id, date, time, video_room_url: videoRoom }).select().single();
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

// Profile update
app.put('/api/profile', authMiddleware, (req, res) => {
  upload.single('avatar')(req, res, async (err) => {
    if (err) return res.status(400).json({ error: err.message });
    try {
      const userId = req.user.id;
      const { bio, subjects, qualifications, experience_years, institution, achievements, affiliations, languages, teaching_style, hourly_rate, website, social_links } = req.body;
      let avatar_url = null;
      if (req.file) {
        const fileExt = path.extname(req.file.originalname);
        const fileName = userId + '/avatar' + fileExt;
        const { data: oldProfile } = await supabase.from('profiles').select('avatar_url').eq('id', userId).single();
        if (oldProfile?.avatar_url) {
          const oldPath = oldProfile.avatar_url.split('/').slice(-2).join('/');
          await supabase.storage.from('avatars').remove([oldPath]);
        }
        const { error: uploadError } = await supabase.storage.from('avatars').upload(fileName, req.file.buffer, { contentType: req.file.mimetype, upsert: true });
        if (uploadError) throw new Error(uploadError.message);
        const { data: urlData } = supabase.storage.from('avatars').getPublicUrl(fileName);
        avatar_url = urlData.publicUrl;
      }
      const updateData = {};
      if (bio !== undefined) updateData.bio = bio;
      if (subjects !== undefined) updateData.subjects = subjects;
      if (qualifications !== undefined) updateData.qualifications = qualifications;
      if (experience_years !== undefined) updateData.experience_years = parseInt(experience_years) || 0;
      if (institution !== undefined) updateData.institution = institution;
      if (achievements !== undefined) updateData.achievements = achievements;
      if (affiliations !== undefined) updateData.affiliations = affiliations;
      if (languages !== undefined) updateData.languages = languages;
      if (teaching_style !== undefined) updateData.teaching_style = teaching_style;
      if (hourly_rate !== undefined) updateData.hourly_rate = parseFloat(hourly_rate) || 0;
      if (website !== undefined) updateData.website = website;
      if (social_links !== undefined) updateData.social_links = social_links;
      if (avatar_url) updateData.avatar_url = avatar_url;
      if (Object.keys(updateData).length === 0) return res.status(400).json({ error: 'No fields to update' });
      const { data, error } = await supabase.from('profiles').update(updateData).eq('id', userId).select().single();
      if (error) return res.status(400).json({ error: error.message });
      res.json({ success: true, profile: data });
    } catch (e) { res.status(500).json({ error: e.message }); }
  });
});

// Materials
app.get('/api/materials', async (req, res) => {
  const { search, type, tutor_id, sort } = req.query;
  let query = supabase.from('materials').select('*, tutor:profiles!materials_tutor_id_fkey(name, avatar_url)');
  if (search) query = query.ilike('title', '%' + search + '%');
  if (type) query = query.eq('type', type);
  if (tutor_id) query = query.eq('tutor_id', tutor_id);
  query = query.order('created_at', { ascending: false });
  const { data, error } = await query;
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});
app.get('/api/materials/:id', async (req, res) => {
  const { data, error } = await supabase.from('materials').select('*, tutor:profiles!materials_tutor_id_fkey(name,avatar_url)').eq('id', req.params.id).single();
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});
app.post('/api/materials', authMiddleware, (req, res) => {
  upload.single('file')(req, res, async (err) => {
    if (err) return res.status(400).json({ error: err.message });
    try {
      const { title, description, type, price } = req.body;
      const tutor_id = req.user.id;
      let file_url = '';
      if (req.file) {
        const fileExt = path.extname(req.file.originalname);
        const fileName = tutor_id + '/' + Date.now() + fileExt;
        const { error } = await supabase.storage.from('materials').upload(fileName, req.file.buffer, { contentType: req.file.mimetype });
        if (error) throw new Error(error.message);
        const { data: urlData } = supabase.storage.from('materials').getPublicUrl(fileName);
        file_url = urlData.publicUrl;
      }
      const { data, error } = await supabase.from('materials').insert({ tutor_id, title, description, type, price: parseFloat(price) || 0, file_url }).select().single();
      if (error) return res.status(400).json({ error: error.message });
      res.json({ success: true, material: data });
    } catch (e) { res.status(500).json({ error: e.message }); }
  });
});
app.put('/api/materials/:id', authMiddleware, (req, res) => {
  upload.single('file')(req, res, async (err) => {
    if (err) return res.status(400).json({ error: err.message });
    try {
      const { data: existing } = await supabase.from('materials').select('tutor_id,file_url').eq('id', req.params.id).single();
      if (!existing || existing.tutor_id !== req.user.id) return res.status(403).json({ error: 'Not allowed' });
      const { title, description, type, price } = req.body;
      let file_url = existing.file_url;
      if (req.file) {
        if (existing.file_url) {
          const oldPath = existing.file_url.split('/').slice(-2).join('/');
          await supabase.storage.from('materials').remove([oldPath]);
        }
        const fileExt = path.extname(req.file.originalname);
        const fileName = req.user.id + '/' + Date.now() + fileExt;
        const { error: uploadError } = await supabase.storage.from('materials').upload(fileName, req.file.buffer, { contentType: req.file.mimetype });
        if (uploadError) throw new Error(uploadError.message);
        const { data: urlData } = supabase.storage.from('materials').getPublicUrl(fileName);
        file_url = urlData.publicUrl;
      }
      const { data, error } = await supabase.from('materials').update({ title, description, type, price: parseFloat(price) || 0, file_url, updated_at: new Date() }).eq('id', req.params.id).select().single();
      if (error) return res.status(400).json({ error: error.message });
      res.json({ success: true, material: data });
    } catch (e) { res.status(500).json({ error: e.message }); }
  });
});
app.delete('/api/materials/:id', authMiddleware, async (req, res) => {
  const { data: existing } = await supabase.from('materials').select('tutor_id,file_url').eq('id', req.params.id).single();
  if (!existing || existing.tutor_id !== req.user.id) return res.status(403).json({ error: 'Not allowed' });
  if (existing.file_url) {
    const oldPath = existing.file_url.split('/').slice(-2).join('/');
    await supabase.storage.from('materials').remove([oldPath]);
  }
  await supabase.from('materials').delete().eq('id', req.params.id);
  res.json({ success: true });
});

// Orders
app.get('/api/sales', authMiddleware, async (req, res) => {
  const userId = req.user.id;
  const { data: materials } = await supabase.from('materials').select('id').eq('tutor_id', userId);
  const materialIds = materials.map(m => m.id);
  if (materialIds.length === 0) return res.json([]);
  const { data, error } = await supabase.from('orders').select('*, material:materials(title), student:profiles!orders_student_id_fkey(name)').in('material_id', materialIds);
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});
app.get('/api/library', authMiddleware, async (req, res) => {
  const student_id = req.user.id;
  const { data: orders, error } = await supabase.from('orders').select('*, material:materials(*)').eq('student_id', student_id);
  if (error) return res.status(400).json({ error: error.message });
  res.json(orders.filter(o => o.material).map(o => o.material));
});
app.post('/api/orders', authMiddleware, async (req, res) => {
  const { material_id } = req.body;
  const student_id = req.user.id;
  const { data: material } = await supabase.from('materials').select('price').eq('id', material_id).single();
  if (!material) return res.status(404).json({ error: 'Material not found' });
  const { data, error } = await supabase.from('orders').insert({ student_id, material_id, amount: material.price }).select().single();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, order: data });
});

// Courses
app.get('/api/courses', async (req, res) => {
  let query = supabase.from('courses').select('*, tutor:profiles!courses_tutor_id_fkey(name, avatar_url)').order('created_at', { ascending: false });
  const { data, error } = await query;
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});
app.get('/api/courses/:id', async (req, res) => {
  const { data, error } = await supabase.from('courses').select('*, tutor:profiles!courses_tutor_id_fkey(name, avatar_url), lessons:course_lessons(*, material:materials(*))').eq('id', req.params.id).single();
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});
app.post('/api/courses', authMiddleware, async (req, res) => {
  const { title, description, price } = req.body;
  const tutor_id = req.user.id;
  const { data, error } = await supabase.from('courses').insert({ tutor_id, title, description, price: parseFloat(price) || 0 }).select().single();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, course: data });
});
app.post('/api/courses/:id/lessons', authMiddleware, async (req, res) => {
  const course_id = req.params.id;
  const { title, description, material_id, order_index = 0 } = req.body;
  const { data: course } = await supabase.from('courses').select('tutor_id').eq('id', course_id).single();
  if (!course || course.tutor_id !== req.user.id) return res.status(403).json({ error: 'Not allowed' });
  const { data, error } = await supabase.from('course_lessons').insert({ course_id, title, description, material_id, order_index }).select().single();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, lesson: data });
});
app.put('/api/courses/:id', authMiddleware, async (req, res) => {
  const { data: course } = await supabase.from('courses').select('tutor_id').eq('id', req.params.id).single();
  if (!course || course.tutor_id !== req.user.id) return res.status(403).json({ error: 'Not allowed' });
  const { title, description, price } = req.body;
  const { data, error } = await supabase.from('courses').update({ title, description, price: parseFloat(price) || 0 }).eq('id', req.params.id).select().single();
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
  const { data, error } = await supabase.from('course_purchases').insert({ student_id, course_id, amount: course.price });
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true });
});

// Live sessions
app.get('/api/live-sessions', async (req, res) => {
  let query = supabase.from('live_sessions').select('*, tutor:profiles!live_sessions_tutor_id_fkey(name, avatar_url)');
  const { data, error } = await query;
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});
app.post('/api/live-sessions', authMiddleware, async (req, res) => {
  const { title, description, price, scheduled_at, duration_minutes = 60 } = req.body;
  const tutor_id = req.user.id;
  const meeting_link = 'https://meet.jit.si/' + Date.now();
  const { data, error } = await supabase.from('live_sessions').insert({ tutor_id, title, description, price, scheduled_at, duration_minutes, meeting_link }).select().single();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, session: data });
});
app.post('/api/live-session-purchases', authMiddleware, async (req, res) => {
  const { live_session_id } = req.body;
  const student_id = req.user.id;
  const { data: session } = await supabase.from('live_sessions').select('price').eq('id', live_session_id).single();
  if (!session) return res.status(404).json({ error: 'Live session not found' });
  const { data, error } = await supabase.from('live_session_purchases').insert({ student_id, live_session_id, amount: session.price });
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true });
});

// Classes
app.get('/api/classes', async (req, res) => {
  let query = supabase.from('classes').select('*, tutor:profiles!classes_tutor_id_fkey(name, avatar_url)');
  const { data, error } = await query;
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});
app.post('/api/classes', authMiddleware, async (req, res) => {
  const { title, description, price, scheduled_at, duration_minutes = 60, max_students = 10 } = req.body;
  const tutor_id = req.user.id;
  const meeting_link = 'https://meet.jit.si/' + Date.now();
  const { data, error } = await supabase.from('classes').insert({ tutor_id, title, description, price, scheduled_at, duration_minutes, max_students, meeting_link }).select().single();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, class: data });
});
app.post('/api/class-enrollments', authMiddleware, async (req, res) => {
  const { class_id } = req.body;
  const student_id = req.user.id;
  const { data: cls } = await supabase.from('classes').select('price').eq('id', class_id).single();
  if (!cls) return res.status(404).json({ error: 'Class not found' });
  const { data, error } = await supabase.from('class_enrollments').insert({ student_id, class_id, amount: cls.price }).select().single();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, enrollment: data });
});

// Mobile money
app.post('/api/mobile-money', authMiddleware, async (req, res) => {
  const { amount, phone, reason } = req.body;
  res.json({ success: true, message: `Payment of $${amount} via mobile money (${phone}) successful. (SIMULATED)` });
});

// Reviews, follows, etc.
app.get('/api/reviews/:tutorId', async (req, res) => {
  const { data, error } = await supabase.from('reviews').select('*, student:profiles!reviews_student_id_fkey(name, avatar_url)').eq('tutor_id', req.params.tutorId).order('created_at', { ascending: false });
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
});
app.post('/api/follow/:tutorId', authMiddleware, async (req, res) => {
  const follower_id = req.user.id;
  const following_id = req.params.tutorId;
  if (follower_id === following_id) return res.status(400).json({ error: 'Cannot follow yourself' });
  const { error } = await supabase.from('follows').insert({ follower_id, following_id });
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true });
});
app.delete('/api/follow/:tutorId', authMiddleware, async (req, res) => {
  const follower_id = req.user.id;
  const following_id = req.params.tutorId;
  const { error } = await supabase.from('follows').delete().eq('follower_id', follower_id).eq('following_id', following_id);
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true });
});
app.get('/api/follow/:tutorId', authMiddleware, async (req, res) => {
  const follower_id = req.user.id;
  const following_id = req.params.tutorId;
  const { data, error } = await supabase.from('follows').select('*').eq('follower_id', follower_id).eq('following_id', following_id).maybeSingle();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ following: !!data });
});
app.get('/api/followers/:tutorId', async (req, res) => {
  const { count, error } = await supabase.from('follows').select('*', { count: 'exact', head: true }).eq('following_id', req.params.tutorId);
  if (error) return res.status(400).json({ error: error.message });
  res.json({ count: count || 0 });
});
app.get('/api/rating/:tutorId', async (req, res) => {
  const { data, error } = await supabase.from('reviews').select('rating').eq('tutor_id', req.params.tutorId);
  if (error) return res.status(400).json({ error: error.message });
  const avg = data.length ? (data.reduce((s, r) => s + r.rating, 0) / data.length).toFixed(1) : 0;
  res.json({ avg, count: data.length });
});
app.get('/api/tutor/:id', async (req, res) => {
  const tutorId = req.params.id;
  const { data: profile, error: profileError } = await supabase.from('profiles').select('*').eq('id', tutorId).eq('role', 'tutor').single();
  if (profileError || !profile) return res.status(404).json({ error: 'Tutor not found' });
  const { data: ratings } = await supabase.from('reviews').select('rating').eq('tutor_id', tutorId);
  const avgRating = ratings.length ? (ratings.reduce((s, r) => s + r.rating, 0) / ratings.length).toFixed(1) : 0;
  const { count: followerCount } = await supabase.from('follows').select('*', { count: 'exact', head: true }).eq('following_id', tutorId);
  const { data: materials } = await supabase.from('materials').select('id, title, type, price, file_url, created_at').eq('tutor_id', tutorId);
  const materialIds = materials.map(m => m.id);
  let salesCount = 0;
  if (materialIds.length) {
    const { count } = await supabase.from('orders').select('*', { count: 'exact', head: true }).in('material_id', materialIds);
    salesCount = count || 0;
  }
  const { data: courses } = await supabase.from('courses').select('id, title, description, price, created_at').eq('tutor_id', tutorId);
  const { data: liveSessions } = await supabase.from('live_sessions').select('id, title, description, price, scheduled_at, duration_minutes').eq('tutor_id', tutorId);
  res.json({ profile, rating: { avg: avgRating, count: ratings.length }, followerCount: followerCount || 0, materials, materialCount: materials.length, salesCount, courses, liveSessions });
});

// Socket.io
io.on('connection', (socket) => {
  console.log('User connected:', socket.id);
  socket.on('message', (data) => io.emit('message', data));
  socket.on('join-room', (roomId) => { socket.join(roomId); socket.to(roomId).emit('user-joined', socket.id); });
  socket.on('offer', ({ to, offer }) => { socket.to(to).emit('offer', { from: socket.id, offer }); });
  socket.on('answer', ({ to, answer }) => { socket.to(to).emit('answer', { from: socket.id, answer }); });
  socket.on('ice-candidate', ({ to, candidate }) => { socket.to(to).emit('ice-candidate', { from: socket.id, candidate }); });
  socket.on('disconnect', () => { console.log('User disconnected:', socket.id); });
});

server.listen(PORT, '0.0.0.0', () => { console.log(`Server running on http://localhost:${PORT}`); });
