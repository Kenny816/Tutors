#!/bin/bash
# Full functional tutoring app with marketplace
set -e

cd ~/tutoring-app

echo "📦 Installing dependencies..."
npm init -y > /dev/null 2>&1
npm install express cors socket.io @supabase/supabase-js stripe

mkdir -p public

# ---------- server.js ----------
cat > server.js << 'SEOF'
const express = require('express');
const cors = require('cors');
const http = require('http');
const { Server } = require('socket.io');
const { createClient } = require('@supabase/supabase-js');
const Stripe = require('stripe');

const app = express();
const server = http.createServer(app);
const io = new Server(server, { cors: { origin: '*' } });
const PORT = 3000;

const SUPABASE_URL = 'https://ouqyioipfxkshydhgymx.supabase.co';
const SUPABASE_SERVICE_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im91cXlpb2lwZnhrc2h5ZGhneW14Iiwicm9sZSI6InNlcnZpY2Vfcm9sZSIsImlhdCI6MTc3ODM1NTMyMywiZXhwIjoyMDkzOTMxMzIzfQ.w_4RocSN4v2pN6cemH-kBEI4nqCSUFY-EBYXclhlOXA';
const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_KEY);
const stripe = new Stripe(process.env.STRIPE_SECRET || 'sk_test_dummy');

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
  const videoRoom = 'https://meet.jit.si/' + Date.now();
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
  const { search, type, tutor_id } = req.query;
  let query = supabase.from('materials').select('*, tutor:profiles!materials_tutor_id_fkey(name)');
  if (search) query = query.ilike('title', `%${search}%`);
  if (type) query = query.eq('type', type);
  if (tutor_id) query = query.eq('tutor_id', tutor_id);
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

app.post('/api/materials', authMiddleware, async (req, res) => {
  const { title, description, type, price, file_url } = req.body;
  const tutor_id = req.user.id;
  const { data, error } = await supabase
    .from('materials')
    .insert({ tutor_id, title, description, type, price, file_url })
    .select()
    .single();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, material: data });
});

app.put('/api/materials/:id', authMiddleware, async (req, res) => {
  const { data: existing } = await supabase.from('materials').select('tutor_id').eq('id', req.params.id).single();
  if (!existing || existing.tutor_id !== req.user.id) return res.status(403).json({ error: 'Not allowed' });
  const { title, description, type, price, file_url } = req.body;
  const { data, error } = await supabase
    .from('materials')
    .update({ title, description, type, price, file_url, updated_at: new Date() })
    .eq('id', req.params.id)
    .select()
    .single();
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true, material: data });
});

app.delete('/api/materials/:id', authMiddleware, async (req, res) => {
  const { data: existing } = await supabase.from('materials').select('tutor_id').eq('id', req.params.id).single();
  if (!existing || existing.tutor_id !== req.user.id) return res.status(403).json({ error: 'Not allowed' });
  const { error } = await supabase.from('materials').delete().eq('id', req.params.id);
  if (error) return res.status(400).json({ error: error.message });
  res.json({ success: true });
});

app.get('/api/sales', authMiddleware, async (req, res) => {
  const userId = req.user.id;
  const { data: materials, error: matError } = await supabase.from('materials').select('id').eq('tutor_id', userId);
  if (matError) return res.status(400).json({ error: matError.message });
  const materialIds = materials.map(m => m.id);
  if (materialIds.length === 0) return res.json([]);
  const { data, error } = await supabase
    .from('orders')
    .select('*, material:materials(title), student:profiles!orders_student_id_fkey(name)')
    .in('material_id', materialIds);
  if (error) return res.status(400).json({ error: error.message });
  res.json(data);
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

// Socket.io
io.on('connection', (socket) => {
  console.log('User connected:', socket.id);
  socket.on('message', (data) => io.emit('message', data));
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`Server running on http://localhost:${PORT}`);
});
SEOF

# ---------- public/index.html ----------
cat > public/index.html << 'HTMLEOF'
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>TutorPro | Marketplace</title>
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
        <a href="#" class="nav-item" data-page="mymaterials" style="display:none"><i class="fas fa-box"></i> <span>My Materials</span></a>
        <a href="#" class="nav-item" data-page="sales" style="display:none"><i class="fas fa-chart-line"></i> <span>Sales</span></a>
        <a href="#" class="nav-item" data-page="sessions"><i class="fas fa-calendar-alt"></i> <span>My Sessions</span></a>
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
      <section id="page-tutors" class="page" style="display:none">
        <h2>Find Tutors</h2>
        <input type="text" id="tutor-search" placeholder="Search by name..." style="margin-bottom:15px">
        <div id="tutors-list" class="grid-list"></div>
      </section>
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
        </div>
        <div id="materials-list" class="grid-list"></div>
      </section>
      <section id="page-mymaterials" class="page" style="display:none">
        <h2>My Materials</h2>
        <button id="add-material-btn" class="btn-primary" style="margin-bottom:15px"><i class="fas fa-plus"></i> Add New</button>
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
          <input type="text" id="mat-url" placeholder="File URL (e.g., Google Drive link)">
          <button id="save-material" class="btn-primary">Save</button>
          <button id="cancel-material" class="btn-primary" style="background:#333">Cancel</button>
        </div>
      </section>
      <section id="page-sales" class="page" style="display:none">
        <h2>Sales</h2>
        <div id="sales-list"></div>
      </section>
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
      <section id="page-profile" class="page" style="display:none">
        <h2>Profile</h2>
        <div class="card" id="profile-info"></div>
      </section>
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

# ---------- public/app.js (fully functional) ----------
cat > public/app.js << 'JSEOF'
let currentUser = null;
let _accessToken = localStorage.getItem('tutorpro_token') || null;

function getToken() {
  if (_accessToken) return _accessToken;
  const stored = localStorage.getItem('tutorpro_token');
  if (stored) { _accessToken = stored; return stored; }
  return null;
}

const sidebar = document.getElementById('sidebar');
const menuToggle = document.getElementById('menu-toggle');
function openSidebar() { sidebar.classList.add('open'); }
function closeSidebar() { sidebar.classList.remove('open'); }
menuToggle.addEventListener('click', () => sidebar.classList.toggle('open'));
document.querySelectorAll('.nav-item').forEach(item => {
  item.addEventListener('click', () => closeSidebar());
});

function showPage(pageId) {
  document.querySelectorAll('.page').forEach(p => p.style.display = 'none');
  const page = document.getElementById('page-' + pageId);
  if (page) { page.style.display = 'block'; page.classList.add('active'); }
  document.querySelectorAll('.nav-item').forEach(i => i.classList.remove('active'));
  const navItem = document.querySelector(`.nav-item[data-page="${pageId}"]`);
  if (navItem) navItem.classList.add('active');
  document.getElementById('page-title').textContent = navItem ? navItem.querySelector('span').textContent : 'TutorPro';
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
  const loggedIn = !!currentUser;
  if (!loggedIn) {
    document.getElementById('sidebar').style.display = 'none';
    document.getElementById('top-bar').style.display = 'none';
    showPage('login');
    return;
  }
  document.getElementById('sidebar').style.display = 'flex';
  document.getElementById('top-bar').style.display = 'flex';
  document.getElementById('user-badge').textContent = currentUser.name + ' (' + currentUser.role + ')';

  // Sidebar visibility
  document.querySelectorAll('.nav-item').forEach(item => {
    const page = item.dataset.page;
    if (page === 'tutors' && currentUser.role === 'tutor') item.style.display = 'none';
    else if ((page === 'mymaterials' || page === 'sales') && currentUser.role !== 'tutor') item.style.display = 'none';
    else if (page === 'marketplace' && currentUser.role === 'tutor') item.style.display = 'none';
    else item.style.display = 'flex';
  });

  closeSidebar();
  showPage('dashboard');
  loadDashboard();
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
async function createMaterial(data) {
  return authFetch('/api/materials', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify(data) });
}
async function updateMaterial(id, data) {
  return authFetch('/api/materials/'+id, { method:'PUT', headers:{'Content-Type':'application/json'}, body: JSON.stringify(data) });
}
async function deleteMaterial(id) {
  return authFetch('/api/materials/'+id, { method:'DELETE' });
}
async function getSales() {
  return authFetch('/api/sales');
}
async function purchaseMaterial(material_id) {
  return authFetch('/api/orders', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify({material_id}) });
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
    actions.innerHTML = `<button class="btn-primary" id="goto-sessions"><i class="fas fa-calendar-alt"></i> View My Sessions</button>
                         <button class="btn-primary" id="goto-mymaterials"><i class="fas fa-box"></i> My Materials</button>`;
    document.getElementById('goto-sessions').addEventListener('click', () => { showPage('sessions'); loadSessionsPage(); });
    document.getElementById('goto-mymaterials').addEventListener('click', () => { showPage('mymaterials'); loadMyMaterials(); });
  } else {
    actions.innerHTML = `<button class="btn-primary" id="goto-marketplace"><i class="fas fa-store"></i> Browse Materials</button>
                         <button class="btn-primary" id="goto-tutors"><i class="fas fa-search"></i> Find a Tutor</button>`;
    document.getElementById('goto-marketplace').addEventListener('click', () => { showPage('marketplace'); loadMarketplace(); });
    document.getElementById('goto-tutors').addEventListener('click', () => { showPage('tutors'); loadTutorsPage(); });
  }
}

// ---------- Tutors page ----------
async function loadTutorsPage() {
  const searchInput = document.getElementById('tutor-search');
  const load = async () => {
    const search = searchInput.value;
    const tutors = await getTutors(search);
    document.getElementById('tutors-list').innerHTML = tutors.map(t => `<div class="tutor-card"><strong>${t.name}</strong><br>${t.email}</div>`).join('');
    const select = document.getElementById('schedule-tutor');
    if (select) select.innerHTML = '<option value="">-- Select Tutor --</option>' + tutors.map(t => `<option value="${t.id}">${t.name}</option>`).join('');
    const marketTutor = document.getElementById('market-tutor');
    if (marketTutor) marketTutor.innerHTML = '<option value="">All Tutors</option>' + tutors.map(t => `<option value="${t.id}">${t.name}</option>`).join('');
  };
  searchInput.addEventListener('input', load);
  load();
}

// ---------- Marketplace ----------
async function loadMarketplace() {
  const tutors = await getTutors();
  const tutorSelect = document.getElementById('market-tutor');
  tutorSelect.innerHTML = '<option value="">All Tutors</option>' + tutors.map(t => `<option value="${t.id}">${t.name}</option>`).join('');
  const searchInput = document.getElementById('market-search');
  const typeSelect = document.getElementById('market-type');
  const render = async () => {
    const params = {};
    if (searchInput.value) params.search = searchInput.value;
    if (typeSelect.value) params.type = typeSelect.value;
    if (tutorSelect.value) params.tutor_id = tutorSelect.value;
    const materials = await getMaterials(params);
    const list = document.getElementById('materials-list');
    if (!materials.length) { list.innerHTML = '<p>No materials found.</p>'; return; }
    list.innerHTML = materials.map(m => `
      <div class="card">
        <strong>${m.title}</strong> <span style="color:#aaa">(${m.type})</span>
        <p>${m.description || ''}</p>
        <p><strong>$${m.price}</strong> by ${m.tutor?.name || 'Unknown'}</p>
        <button class="btn-primary" onclick="window.buyMaterial(${m.id})" style="font-size:0.9rem">Buy</button>
      </div>
    `).join('');
  };
  searchInput.addEventListener('input', render);
  typeSelect.addEventListener('change', render);
  tutorSelect.addEventListener('change', render);
  render();
}

window.buyMaterial = async function(materialId) {
  try {
    const res = await purchaseMaterial(materialId);
    if (res.success) alert('Purchase successful!');
    else alert('Purchase failed: ' + (res.error || ''));
  } catch (e) { alert('Error: ' + e.message); }
};

// ---------- My Materials ----------
async function loadMyMaterials() {
  const materials = await getMaterials({ tutor_id: currentUser.id });
  const list = document.getElementById('my-materials-list');
  if (!materials.length) { list.innerHTML = '<p>You haven\'t uploaded any materials yet.</p>'; }
  else {
    list.innerHTML = materials.map(m => `
      <div class="card" style="margin-bottom:10px">
        <strong>${m.title}</strong> (${m.type}) – $${m.price}
        <p>${m.description}</p>
        <button class="btn-primary" onclick="window.editMaterial(${m.id})" style="font-size:0.8rem"><i class="fas fa-edit"></i></button>
        <button class="btn-primary" onclick="window.deleteMaterialById(${m.id})" style="font-size:0.8rem; background:#e11d48"><i class="fas fa-trash"></i></button>
      </div>
    `).join('');
  }
  document.getElementById('add-material-btn').addEventListener('click', () => showMaterialForm());
}

window.editMaterial = async function(id) {
  const res = await fetch('/api/materials/'+id);
  const m = await res.json();
  document.getElementById('edit-material-id').value = m.id;
  document.getElementById('mat-title').value = m.title;
  document.getElementById('mat-description').value = m.description;
  document.getElementById('mat-type').value = m.type;
  document.getElementById('mat-price').value = m.price;
  document.getElementById('mat-url').value = m.file_url;
  document.getElementById('material-form').style.display = 'block';
};

window.deleteMaterialById = async function(id) {
  if (confirm('Delete this material?')) {
    await deleteMaterial(id);
    loadMyMaterials();
  }
};

function showMaterialForm(edit = false) {
  if (!edit) {
    document.getElementById('edit-material-id').value = '';
    document.getElementById('mat-title').value = '';
    document.getElementById('mat-description').value = '';
    document.getElementById('mat-type').value = 'video';
    document.getElementById('mat-price').value = '';
    document.getElementById('mat-url').value = '';
  }
  document.getElementById('material-form').style.display = 'block';
}

document.getElementById('save-material').addEventListener('click', async () => {
  const id = document.getElementById('edit-material-id').value;
  const data = {
    title: document.getElementById('mat-title').value,
    description: document.getElementById('mat-description').value,
    type: document.getElementById('mat-type').value,
    price: parseFloat(document.getElementById('mat-price').value) || 0,
    file_url: document.getElementById('mat-url').value
  };
  if (id) await updateMaterial(id, data);
  else await createMaterial(data);
  document.getElementById('material-form').style.display = 'none';
  loadMyMaterials();
});
document.getElementById('cancel-material').addEventListener('click', () => {
  document.getElementById('material-form').style.display = 'none';
});

// ---------- Sales page ----------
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

// ---------- Sessions ----------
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

// ---------- Profile ----------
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
    updateUI();
    connectSocket();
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
    else if (page === 'mymaterials') loadMyMaterials();
    else if (page === 'sales') loadSalesPage();
    else if (page === 'sessions') loadSessionsPage();
    else if (page === 'chat') document.getElementById('chat-box').innerHTML = '';
    else if (page === 'profile') loadProfile();
    else if (page === 'subscription') loadSubscription();
  });
});

document.getElementById('show-register').addEventListener('click', () => showPage('register'));
document.getElementById('show-login').addEventListener('click', () => showPage('login'));

// Chat
let socket;
function connectSocket() {
  if (socket) socket.disconnect();
  socket = io();
  socket.on('message', (data) => {
    const chatBox = document.getElementById('chat-box');
    chatBox.innerHTML += `<div><strong>${data.user}:</strong> ${data.text}</div>`;
    chatBox.scrollTop = chatBox.scrollHeight;
  });
}
document.getElementById('chat-send').addEventListener('click', () => {
  const input = document.getElementById('chat-input');
  if (input.value.trim() && socket) {
    socket.emit('message', { user: currentUser?.name || 'Guest', text: input.value.trim() });
    input.value = '';
  }
});
document.getElementById('chat-input').addEventListener('keypress', (e) => { if (e.key === 'Enter') document.getElementById('chat-send').click(); });

updateUI();
JSEOF

echo "✅ Setup complete. Start the server with: node server.js"
