const fs = require('fs');
let app = fs.readFileSync('public/app.js', 'utf8');

// ---------- 1. Replace loadDashboard to show full profile card ----------
const newDashboard = `
async function loadDashboard() {
  document.getElementById('welcome-name').textContent = currentUser.name;
  const subtitle = document.getElementById('dashboard-subtitle');
  if (subtitle) subtitle.textContent = currentUser.role === 'tutor' ? "Here's your teaching summary" : "Here's your learning summary";

  // ----- Profile card at top of dashboard -----
  try {
    const profile = await getMe(); // full profile
    const avatar = profile.avatar_url
      ? \`<img src="\${profile.avatar_url}" style="width:60px;height:60px;border-radius:50%;object-fit:cover;border:2px solid #333">\`
      : '';
    const bio = profile.bio ? \`<p>\${profile.bio}</p>\` : '';
    const subjects = profile.subjects ? \`<p><strong>Subjects:</strong> \${profile.subjects}</p>\` : '';
    const ratingHtml = profile.role === 'tutor' ? await getTutorRatingHtml(profile.id) : '';
    const followerHtml = profile.role === 'tutor' ? await getFollowerCountHtml(profile.id) : '';

    const profileCard = document.getElementById('profile-card');
    if (profileCard) {
      profileCard.innerHTML = \`
        <div style="display:flex; gap:15px; align-items:center; flex-wrap:wrap">
          \${avatar}
          <div>
            <h3>\${profile.name} <span style="color:#aaa; font-size:0.9rem">(\${profile.role})</span></h3>
            \${bio}
            \${subjects}
            \${ratingHtml}
            \${followerHtml}
            \${profile.role === 'tutor' ? \`<button class="btn-primary" onclick="showTutorProfile('\${profile.id}')" style="font-size:0.8rem">View Public Profile</button>\` : ''}
          </div>
        </div>
      \`;
    }
  } catch (e) { /* ignore */ }

  // ----- Stats cards (unchanged) -----
  try {
    const stats = await getStats();
    document.getElementById('stats-cards').innerHTML = \`
      <div class="stat-card"><i class="fas fa-book"></i><h2>\${stats.totalSessions}</h2><p>Total Sessions</p></div>
      <div class="stat-card"><i class="fas fa-check-circle"></i><h2>\${stats.completedSessions}</h2><p>Completed</p></div>
      <div class="stat-card"><i class="fas fa-clock"></i><h2>\${stats.hoursLearned}</h2><p>Hours</p></div>\`;
  } catch (e) { document.getElementById('stats-cards').innerHTML = '<p class="error">Could not load stats.</p>'; }

  // ----- Upcoming sessions (unchanged) -----
  try {
    const upcoming = await getUpcomingSessions();
    const cont = document.getElementById('upcoming-sessions');
    if (!upcoming.length) cont.innerHTML = '<p>No upcoming sessions.</p>';
    else cont.innerHTML = upcoming.map(s => {
      const otherName = currentUser.role === 'student' ? s.tutor?.name : s.student?.name;
      const otherAvatar = currentUser.role === 'student' ? s.tutor?.avatar_url : s.student?.avatar_url;
      const avatarHtml = otherAvatar ? \`<img src="\${otherAvatar}" style="width:24px;height:24px;border-radius:50%;vertical-align:middle;margin-right:5px">\` : '';
      return \`
        <div style="margin-bottom:10px">
          \${avatarHtml}<strong>\${otherName}</strong> – \${s.date} \${s.time}
          <br><a href="\${s.video_room_url}" target="_blank">Join Room</a>
          <button class="btn-primary" onclick="startVideoCall('\${s.video_room_url}')" style="font-size:0.8rem; margin-left:5px">
            \${currentUser.role === 'tutor' ? 'Start Video Call' : 'Join Video Call'}
          </button>
        </div>`;
    }).join('');
  } catch (e) { document.getElementById('upcoming-sessions').innerHTML = '<p class="error">Could not load sessions.</p>'; }

  // ----- Quick actions (unchanged) -----
  const actions = document.querySelector('.quick-actions');
  if (currentUser.role === 'tutor') {
    actions.innerHTML = \`<button class="btn-primary" onclick="showPage('sessions');loadSessionsPage();">View My Sessions</button>
                         <button class="btn-primary" onclick="showPage('mymaterials');loadMyMaterials();">My Materials</button>
                         <button class="btn-primary" onclick="showPage('live');loadLiveSessions();">Create Live Session</button>\`;
  } else {
    actions.innerHTML = \`<button class="btn-primary" onclick="showPage('marketplace');loadMarketplace();">Trending Materials</button>
                         <button class="btn-primary" onclick="showPage('courses');loadCourses();">Trending Courses</button>
                         <button class="btn-primary" onclick="showPage('live');loadLiveSessions();">Upcoming Live Sessions</button>\`;
  }
}

// Helper functions for dashboard
async function getTutorRatingHtml(tutorId) {
  try {
    const res = await fetch('/api/rating/' + tutorId);
    const data = await res.json();
    return \`<span>⭐ \${data.avg} (\${data.count} reviews)</span>\`;
  } catch (e) { return ''; }
}

async function getFollowerCountHtml(tutorId) {
  try {
    const res = await fetch('/api/followers/' + tutorId);
    const data = await res.json();
    return \`<span> · \${data.count} followers</span>\`;
  } catch (e) { return ''; }
}
`;

app = app.replace(/async function loadDashboard\(\) \{[\s\S]*?\n\}/, newDashboard);

// ---------- 2. Ensure all tutor cards show avatar & rating ----------
// The loadTutorsPage already does this, but we'll ensure getTutors returns avatar_url.
// The backend /tutors route currently returns id, name, email. We need to add avatar_url.
// So we must patch the server too. Let's handle that separately.

// ---------- 3. Add profile-card div in index.html if not present ----------
// We'll do that with a sed command.

fs.writeFileSync('public/app.js', app);
console.log('Dashboard profile added.');
