let currentUser = null;
let _accessToken = localStorage.getItem('tutorpro_token') || null;
function getToken() { if (_accessToken) return _accessToken; const s = localStorage.getItem('tutorpro_token'); if (s) { _accessToken = s; return s; } return null; }

// Currency
let userCurrency = JSON.parse(localStorage.getItem('tutorpro_currency')) || { code: 'USD', symbol: '$', mobileMoney: 'Mobile Money' };
async function detectCountry() { try { const r = await fetch('https://ipapi.co/json/'); const d = await r.json(); if (d && d.currency) { userCurrency = getCurrencyInfo(d.currency); localStorage.setItem('tutorpro_currency', JSON.stringify(userCurrency)); } } catch(e) {} }
function getCurrencyInfo(c) {
  const m = { KES:{code:'KES',symbol:'KSh',mobileMoney:'M-Pesa (Safaricom)'}, NGN:{code:'NGN',symbol:'₦',mobileMoney:'Mobile Money (e.g. Opay)'}, GHS:{code:'GHS',symbol:'GH₵',mobileMoney:'MTN Mobile Money'}, UGX:{code:'UGX',symbol:'USh',mobileMoney:'Airtel Money / MTN'}, TZS:{code:'TZS',symbol:'TSh',mobileMoney:'M-Pesa (Vodacom)'}, ZAR:{code:'ZAR',symbol:'R',mobileMoney:'Mobile Money'}, USD:{code:'USD',symbol:'$',mobileMoney:'Mobile Money'}, EUR:{code:'EUR',symbol:'€',mobileMoney:'Mobile Money'}, GBP:{code:'GBP',symbol:'£',mobileMoney:'Mobile Money'} };
  return m[c] || { code:c, symbol:c, mobileMoney:'Mobile Money' };
}
function formatPrice(a) { return userCurrency.symbol + parseFloat(a).toFixed(2); }
function mobileMoneyPrompt(t,p) { return 'Enter ' + userCurrency.mobileMoney + ' number to pay ' + userCurrency.symbol + p + ' for "' + t + '"'; }

// Socket & WebRTC
const socket = io();
let localStream, pc, isMuted=false, isVideoOff=false;
let msgCount=0, recentMsgs=[];
socket.on('message', d => {
  recentMsgs.push({ user:d.user, text:d.text, time:new Date().toLocaleTimeString() });
  if (recentMsgs.length>20) recentMsgs.shift();
  if (!document.getElementById('page-chat')||document.getElementById('page-chat').style.display==='none') { msgCount++; updateBadge(); }
  const b = document.getElementById('chat-box'); if(b) { b.innerHTML+='<div><strong>'+d.user+':</strong> '+d.text+'</div>'; b.scrollTop=b.scrollHeight; }
});
function updateBadge() { const b=document.getElementById('message-badge'); if(!b)return; if(msgCount>0){b.textContent=msgCount;b.style.display='inline-block'}else{b.style.display='none'} }

async function startVideo() { localStream = await navigator.mediaDevices.getUserMedia({video:true,audio:true}); document.getElementById('local-video').srcObject=localStream; }
async function createPC(rid) {
  pc = new RTCPeerConnection({iceServers:[{urls:'stun:stun.l.google.com:19302'}]});
  pc.onicecandidate = e => { if(e.candidate) socket.emit('ice-candidate',{to:rid,candidate:e.candidate}); };
  pc.ontrack = e => { document.getElementById('remote-video').srcObject = e.streams[0]; };
  localStream.getTracks().forEach(t => pc.addTrack(t, localStream));
}
async function joinRoom(rid) { await startVideo(); await createPC(rid); socket.emit('join-room',rid);
  socket.on('user-joined', async uid => { const o=await pc.createOffer(); await pc.setLocalDescription(o); socket.emit('offer',{to:uid,offer:o}); });
  socket.on('offer', async ({from,offer}) => { await pc.setRemoteDescription(new RTCSessionDescription(offer)); const a=await pc.createAnswer(); await pc.setLocalDescription(a); socket.emit('answer',{to:from,answer:a}); });
  socket.on('answer', async ({answer}) => { await pc.setRemoteDescription(new RTCSessionDescription(answer)); });
  socket.on('ice-candidate', async ({candidate}) => { if(candidate) await pc.addIceCandidate(new RTCIceCandidate(candidate)); });
  document.getElementById('video-container').style.display='flex';
}
function toggleMute() { if(localStream){ const a=localStream.getAudioTracks()[0]; if(a){a.enabled=!a.enabled;isMuted=!isMuted;} document.getElementById('mute-btn').textContent=isMuted?'Unmute':'Mute'; } }
function toggleVideo() { if(localStream){ const v=localStream.getVideoTracks()[0]; if(v){v.enabled=!v.enabled;isVideoOff=!isVideoOff;} document.getElementById('video-off-btn').textContent=isVideoOff?'Start Video':'Stop Video'; } }
function hangUp() { if(pc)pc.close(); if(localStream)localStream.getTracks().forEach(t=>t.stop()); document.getElementById('local-video').srcObject=null; document.getElementById('remote-video').srcObject=null; document.getElementById('video-container').style.display='none'; pc=null;localStream=null; }

// authFetch
async function authFetch(url, opts={}) { const t=getToken(); if(!t)throw new Error('No token'); opts.headers={...opts.headers,Authorization:'Bearer '+t}; const r=await fetch(url,opts); if(!r.ok)throw new Error('Req failed '+r.status); return r.json(); }

// API calls (same as before, all defined)
async function register(n,e,p,r) { const res=await fetch('/register',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({name:n,email:e,password:p,role:r})}); return res.json(); }
async function login(e,p) { const res=await fetch('/login',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email:e,password:p})}); return res.json(); }
async function getMe() { return authFetch('/api/me'); }
async function getStats() { return authFetch('/api/stats'); }
async function getUpcoming() { return authFetch('/api/sessions/upcoming'); }
async function getTutors(s) { let u='/tutors'; if(s)u+='?search='+encodeURIComponent(s); const r=await fetch(u); return r.json(); }
async function schedule(tid,d,t) { return authFetch('/api/sessions',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({tutor_id:tid,date:d,time:t})}); }
async function getMaterials(p={}) { const q=new URLSearchParams(p).toString(); const r=await fetch('/api/materials'+(q?'?'+q:'')); return r.json(); }
async function createMaterial(fd) { return authFetch('/api/materials',{method:'POST',body:fd}); }
async function updateMaterial(id,fd) { return authFetch('/api/materials/'+id,{method:'PUT',body:fd}); }
async function deleteMaterial(id) { return authFetch('/api/materials/'+id,{method:'DELETE'}); }
async function getSales() { return authFetch('/api/sales'); }
async function getLibrary() { return authFetch('/api/library'); }
async function getCourses() { const r=await fetch('/api/courses'); return r.json(); }
async function createCourse(d) { return authFetch('/api/courses',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(d)}); }
async function updateCourse(id,d) { return authFetch('/api/courses/'+id,{method:'PUT',headers:{'Content-Type':'application/json'},body:JSON.stringify(d)}); }
async function deleteCourse(id) { return authFetch('/api/courses/'+id,{method:'DELETE'}); }
async function getCourseDetail(id) { const r=await fetch('/api/courses/'+id); return r.json(); }
async function addLesson(cid,d) { return authFetch('/api/courses/'+cid+'/lessons',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(d)}); }
async function getLive() { const r=await fetch('/api/live-sessions'); return r.json(); }
async function createLive(d) { return authFetch('/api/live-sessions',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(d)}); }
async function getClasses(s) { let u='/api/classes'; if(s)u+='?search='+encodeURIComponent(s); const r=await fetch(u); return r.json(); }
async function createClass(d) { return authFetch('/api/classes',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(d)}); }
async function enrollClass(id) { return authFetch('/api/class-enrollments',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({class_id:id})}); }
async function mobilePay(a,r,p) { const res=await authFetch('/api/mobile-money',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({amount:a,reason:r,phone:p})}); alert(res.message||'Payment ok'); }
async function follow(tid) { await authFetch('/api/follow/'+tid,{method:'POST'}); loadTutorsPage(); }
async function unfollow(tid) { await authFetch('/api/follow/'+tid,{method:'DELETE'}); loadTutorsPage(); }
async function getRating(tid) { const r=await fetch('/api/rating/'+tid); return r.json(); }
async function getFollowers(tid) { const r=await fetch('/api/followers/'+tid); return r.json(); }

// UI Helpers
function showPage(pid) {
  document.querySelectorAll('.page').forEach(p=>p.style.display='none');
  const pg=document.getElementById('page-'+pid); if(pg)pg.style.display='block';
  document.getElementById('page-title').textContent = pid==='dashboard'?'TutorPro':pid.charAt(0).toUpperCase()+pid.slice(1);
  const back=document.getElementById('back-btn'); if(back) back.style.display = (pid==='dashboard'||pid==='login'||pid==='register')?'none':'inline-block';
  if(pid==='chat'){msgCount=0;updateBadge();}
}
function updateUI() {
  const t=getToken();
  if(t && !currentUser) { getMe().then(u=>{currentUser=u;finishUI();}).catch(()=>{localStorage.removeItem('tutorpro_token');_accessToken=null;showPage('login');}); return; }
  finishUI();
}
function finishUI() {
  if(!currentUser){document.getElementById('top-bar').style.display='none';showPage('login');return;}
  document.getElementById('top-bar').style.display='flex';
  document.getElementById('user-badge').textContent=currentUser.name+' ('+currentUser.role+')';
  showPage('dashboard'); loadDashboard();
}

// Dashboard
async function loadDashboard() {
  document.getElementById('welcome-name').textContent=currentUser.name;
  const sub=document.getElementById('dashboard-subtitle'); if(sub)sub.textContent=currentUser.role==='tutor'?"Here's your teaching summary":"Here's your learning summary";
  const pc=document.getElementById('profile-card');
  if(pc){
    try{
      const p=await getMe();
      const av=p.avatar_url?'<img src="'+p.avatar_url+'" style="width:200px;height:200px;border-radius:50%;object-fit:cover">':'';
      const bio=p.bio?'<p>'+p.bio+'</p>':'';
      const subj=p.subjects?'<p><strong>Subjects:</strong> '+p.subjects+'</p>':'';
      const rat=p.role==='tutor'?await getRatingHtml(p.id):'';
      const fol=p.role==='tutor'?await getFollowerHtml(p.id):'';
      pc.innerHTML='<div style="display:flex;flex-direction:column;align-items:center;text-align:center;gap:10px">'+av+'<div><h3>'+p.name+' <span style="color:#aaa;font-size:0.9rem">('+p.role+')</span></h3>'+bio+subj+rat+fol+(p.role==='tutor'?'<button class="btn-primary" onclick="showTutorProfile(\''+p.id+'\')" style="font-size:0.8rem;margin-top:5px">View Public Profile</button>':'')+'</div></div>';
    }catch(e){}
  }
  renderNav();
  try{ const s=await getStats(); document.getElementById('stats-cards').innerHTML='<div class="stat-card"><i class="fas fa-book"></i><h2>'+s.totalSessions+'</h2><p>Total Sessions</p></div><div class="stat-card"><i class="fas fa-check-circle"></i><h2>'+s.completedSessions+'</h2><p>Completed</p></div><div class="stat-card"><i class="fas fa-clock"></i><h2>'+s.hoursLearned+'</h2><p>Hours</p></div>'; }catch(e){}
  try{ const u=await getUpcoming(); const c=document.getElementById('upcoming-sessions'); if(!u.length)c.innerHTML='<p>No upcoming sessions.</p>'; else c.innerHTML=u.map(s=>'<div style="margin-bottom:10px"><strong>'+(currentUser.role==='student'?s.tutor?.name:s.student?.name)+'</strong> – '+s.date+' '+s.time+'<br><a href="'+s.video_room_url+'" target="_blank">Join Room</a><button class="btn-primary" onclick="startVideoCall(\''+s.video_room_url+'\')" style="font-size:0.8rem;margin-left:5px">'+(currentUser.role==='tutor'?'Start Video Call':'Join Video Call')+'</button></div>').join(''); }catch(e){}
  try{ const r=await getUpcoming(); const d=document.getElementById('recent-activity'); if(!r.length)d.innerHTML='<p>No recent activity.</p>'; else d.innerHTML=r.slice(0,3).map(s=>'<div>Session with <strong>'+(currentUser.role==='student'?s.tutor?.name:s.student?.name)+'</strong> on '+s.date+'</div>').join(''); }catch(e){}
  const md=document.getElementById('recent-messages'); if(md){ if(recentMsgs.length>0){ md.innerHTML=recentMsgs.slice(-5).map(m=>'<div style="margin-bottom:5px"><strong>'+m.user+':</strong> '+m.text+' <span style="color:#aaa;font-size:0.75rem">'+m.time+'</span></div>').join(''); }else{md.innerHTML='<p>No messages yet.</p>';} }
  const a=document.querySelector('.quick-actions');
  if(currentUser.role==='tutor'){ a.innerHTML='<button class="btn-primary" onclick="showPage(\'sessions\');loadSessionsPage();">View My Sessions</button><button class="btn-primary" onclick="showPage(\'mymaterials\');loadMyMaterials();">My Materials</button><button class="btn-primary" onclick="showPage(\'live\');loadLivePage();">Create Live Session</button>'; }
  else{ a.innerHTML='<button class="btn-primary" onclick="showPage(\'marketplace\');loadMarketplace();">Trending Videos</button><button class="btn-primary" onclick="showPage(\'courses\');loadCoursesPage();">Trending Courses</button><button class="btn-primary" onclick="showPage(\'live\');loadLivePage();">Upcoming Live Sessions</button>'; }
}
async function getRatingHtml(id) { try{ const r=await getRating(id); return '<span>⭐ '+r.avg+' ('+r.count+' reviews)</span>'; }catch(e){return '';} }
async function getFollowerHtml(id) { try{ const r=await getFollowers(id); return '<span> · '+r.count+' followers</span>'; }catch(e){return '';} }
function renderNav() {
  const g=document.getElementById('dashboard-nav'); if(!g)return;
  const items=[ {p:'tutors',i:'fa-chalkboard-teacher',l:'Find Tutors',r:['student']}, {p:'marketplace',i:'fa-video',l:'Videos',r:['student']}, {p:'courses',i:'fa-graduation-cap',l:'Courses',r:['all']}, {p:'library',i:'fa-book-open',l:'My Library',r:['student']}, {p:'mymaterials',i:'fa-box',l:'My Materials',r:['tutor']}, {p:'mycourses',i:'fa-graduation-cap',l:'My Courses',r:['tutor']}, {p:'sales',i:'fa-chart-line',l:'Sales',r:['tutor']}, {p:'sessions',i:'fa-calendar-alt',l:'My Sessions',r:['all']}, {p:'classes',i:'fa-school',l:'Classes',r:['all']}, {p:'live',i:'fa-video',l:'Live Sessions',r:['all']}, {p:'video-call',i:'fa-phone-video',l:'Video Call',r:['all']}, {p:'chat',i:'fa-comments',l:'Messages',r:['all']}, {p:'profile',i:'fa-user',l:'Profile',r:['all']}, {p:'subscription',i:'fa-credit-card',l:'Subscription',r:['all']} ];
  g.innerHTML=items.filter(it=>it.r.includes('all')||it.r.includes(currentUser.role)).map(it=>'<a href="#" onclick="event.preventDefault();showPage(\''+it.p+'\');return false;"><i class="fas '+it.i+'"></i><span>'+it.l+'</span></a>').join('');
}

// Page loaders
async function loadTutorsPage() {
  const tutors=await getTutors(); const list=document.getElementById('tutors-list'); list.innerHTML='';
  if(!tutors.length){list.innerHTML='<p>No tutors found.</p>';return;}
  for(const t of tutors){
    const rat=await getRating(t.id); const fol=await getFollowers(t.id);
    const fRes=await authFetch('/api/follow/'+t.id).catch(()=>({following:false}));
    const isF=fRes?.following||false;
    const card=document.createElement('div'); card.className='card';
    card.innerHTML='<div style="display:flex;gap:10px;align-items:center">'+(t.avatar_url?'<img src="'+t.avatar_url+'" style="width:40px;height:40px;border-radius:50%;object-fit:cover">':'')+'<div><strong style="cursor:pointer;text-decoration:underline" onclick="showTutorProfile(\''+t.id+'\')">'+t.name+'</strong><br>'+t.email+'<div style="color:#aaa;font-size:0.8rem">⭐ '+rat.avg+' ('+rat.count+' reviews) · <span id="followers-'+t.id+'">'+fol.count+'</span> followers</div></div></div><button class="btn-icon" onclick="toggleTutorMaterials(\''+t.id+'\')" title="View Materials"><i class="fas fa-box-open"></i></button>'+(currentUser&&currentUser.role==='student'?(isF?'<button class="btn-icon" style="background:#333" onclick="unfollow(\''+t.id+'\')" title="Unfollow"><i class="fas fa-user-minus"></i></button>':'<button class="btn-icon" onclick="follow(\''+t.id+'\')" title="Follow"><i class="fas fa-user-plus"></i></button>'):'')+'<button class="btn-icon" onclick="showReviews(\''+t.id+'\')" title="Reviews"><i class="fas fa-comment-dots"></i></button><div id="tutor-materials-'+t.id+'" style="display:none;margin-top:10px"></div><div id="reviews-'+t.id+'" style="display:none;margin-top:10px"></div>';
    list.appendChild(card);
  }
  document.getElementById('tutor-search').oninput=e=>{ const q=e.target.value.toLowerCase(); document.querySelectorAll('#tutors-list .card').forEach(c=>c.style.display=c.textContent.toLowerCase().includes(q)?'':'none'); };
}
window.toggleTutorMaterials=async(tid,name)=>{ const c=document.getElementById('tutor-materials-'+tid); if(c.style.display==='none'){ c.style.display='block'; c.innerHTML='<p>Loading...</p>'; const mats=await getMaterials({tutor_id:tid}); if(!mats.length)c.innerHTML='<p>No materials.</p>'; else c.innerHTML=mats.map(m=>'<div class="card" style="margin-top:8px"><strong>'+m.title+'</strong> ('+m.type+') - '+formatPrice(m.price)+'<p>'+(m.description||'')+'</p><button class="btn-icon" onclick="buyWithMM('+m.id+',\'material\')" title="Buy"><i class="fas fa-shopping-cart"></i></button></div>').join(''); }else{c.style.display='none';} };
window.showTutorProfile=async(tid)=>{ showPage('tutor-profile'); const cont=document.getElementById('tutor-profile-content'); cont.innerHTML='<p>Loading...</p>'; try{ const r=await fetch('/api/tutor/'+tid); const d=await r.json(); if(!d.profile){cont.innerHTML='<p class="error">Tutor not found.</p>';return;} const p=d.profile; const av=p.avatar_url?'<img src="'+p.avatar_url+'" style="width:250px;height:250px;border-radius:50%;object-fit:cover">':''; cont.innerHTML='<div class="card" style="text-align:center"><div style="display:flex;flex-direction:column;align-items:center;gap:10px;margin-bottom:20px">'+av+'<div><h2>'+p.name+'</h2><p>⭐ '+d.rating.avg+' ('+d.rating.count+' reviews) · <span id="pf-fc">'+d.followerCount+'</span> followers</p></div></div><div style="text-align:left;padding:10px 0;line-height:2"><p><i class="fas fa-book" style="margin-right:8px;color:#3b82f6;width:20px"></i><strong>Subjects:</strong> '+(p.subjects||'Not specified')+'</p><p><i class="fas fa-certificate" style="margin-right:8px;color:#3b82f6"></i><strong>Qualifications:</strong> '+(p.qualifications||'Not specified')+'</p><p><i class="fas fa-briefcase" style="margin-right:8px;color:#3b82f6"></i><strong>Experience:</strong> '+(p.experience_years||0)+' years</p><p><i class="fas fa-university" style="margin-right:8px;color:#3b82f6"></i><strong>Institution:</strong> '+(p.institution||'Not specified')+'</p><p><i class="fas fa-chalkboard-teacher" style="margin-right:8px;color:#3b82f6"></i><strong>Teaching Style:</strong> '+(p.teaching_style||'Not specified')+'</p><p><i class="fas fa-language" style="margin-right:8px;color:#3b82f6"></i><strong>Languages:</strong> '+(p.languages||'Not specified')+'</p><p><i class="fas fa-clock" style="margin-right:8px;color:#3b82f6"></i><strong>Hourly Rate:</strong> '+formatPrice(p.hourly_rate||0)+'</p></div><div class="stats-grid" style="margin-bottom:20px"><div class="stat-card"><i class="fas fa-box"></i><h2>'+d.materialCount+'</h2><p>Materials</p></div><div class="stat-card"><i class="fas fa-chart-line"></i><h2>'+d.salesCount+'</h2><p>Sales</p></div><div class="stat-card"><i class="fas fa-graduation-cap"></i><h2>'+d.courses.length+'</h2><p>Courses</p></div><div class="stat-card"><i class="fas fa-video"></i><h2>'+d.liveSessions.length+'</h2><p>Live</p></div></div><hr><h3>Published Materials</h3><div class="grid-list">'+(d.materials.length?d.materials.map(m=>'<div class="card"><strong>'+m.title+'</strong> ('+m.type+') - '+formatPrice(m.price)+(m.file_url?' <a href="'+m.file_url+'" target="_blank">View</a>':'')+'</div>').join(''):'<p>No materials.</p>')+'</div><h3>Courses</h3><div class="grid-list">'+(d.courses.length?d.courses.map(c=>'<div class="card"><strong>'+c.title+'</strong> - '+formatPrice(c.price)+'<p>'+(c.description||'')+'</p></div>').join(''):'<p>No courses.</p>')+'</div><h3>Live Sessions</h3><div class="grid-list">'+(d.liveSessions.length?d.liveSessions.map(ls=>'<div class="card"><strong>'+ls.title+'</strong> - '+formatPrice(ls.price)+'<p>'+new Date(ls.scheduled_at).toLocaleString()+' - '+ls.duration_minutes+' min</p></div>').join(''):'<p>No live sessions.</p>')+'</div><hr><h3>Bio</h3><p>'+(p.bio||'No bio yet.')+'</p><h3>Achievements</h3><p>'+(p.achievements||'None listed')+'</p><h3>Affiliations</h3><p>'+(p.affiliations||'None listed')+'</p>'+(currentUser&&currentUser.id!==tid?'<button class="btn-primary" id="follow-btn" onclick="toggleFollowProfile(\''+tid+'\')">'+(false?'<i class="fas fa-user-minus"></i> Unfollow':'<i class="fas fa-user-plus"></i> Follow')+'</button>':'')+'</div>'; }catch(e){cont.innerHTML='<p class="error">Error loading profile.</p>';} };
window.toggleFollowProfile=async(tid)=>{ const btn=document.getElementById('follow-btn'); if(!btn)return; const isF=btn.innerHTML.includes('Unfollow'); if(isF){ await authFetch('/api/follow/'+tid,{method:'DELETE'}); btn.innerHTML='<i class="fas fa-user-plus"></i> Follow'; }else{ await authFetch('/api/follow/'+tid,{method:'POST'}); btn.innerHTML='<i class="fas fa-user-minus"></i> Unfollow'; } };

async function loadMarketplace() {
  const trending=await getMaterials({type:'video'}); document.getElementById('trending-videos').innerHTML=trending.length?trending.map(m=>'<div class="card"><strong>'+m.title+'</strong> - '+formatPrice(m.price)+' <button class="btn-icon" onclick="buyWithMM('+m.id+',\'material\')" title="Buy"><i class="fas fa-shopping-cart"></i></button></div>').join(''):'<p>No videos.</p>';
  // (top tutors and newest omitted for brevity but full version can be added)
}
async function loadCoursesPage() {
  const courses=await getCourses(); const list=document.getElementById('courses-list');
  if(!courses.length){list.innerHTML='<p>No courses.</p>';return;}
  list.innerHTML=courses.map(c=>'<div class="card"><strong>'+c.title+'</strong> - '+formatPrice(c.price)+'<p>'+(c.description||'')+'</p><button class="btn-icon" onclick="viewCourse('+c.id+')" title="View"><i class="fas fa-eye"></i></button><button class="btn-icon" onclick="buyCourse('+c.id+')" title="Buy"><i class="fas fa-shopping-cart"></i></button></div>').join('');
}
window.viewCourse=async(id)=>{ const c=await getCourseDetail(id); let h='<h3>'+c.title+'</h3><p>'+c.description+'</p><p>Price: '+formatPrice(c.price)+'</p><h4>Lessons:</h4><ul>'; c.lessons.forEach(l=>h+='<li>'+l.title+'</li>'); h+='</ul>'; document.getElementById('course-detail').innerHTML=h; document.getElementById('course-detail').style.display='block'; };
window.buyCourse=async(id)=>{ const c=await getCourseDetail(id); const phone=prompt(mobileMoneyPrompt(c.title,c.price)); if(phone){ await mobilePay(c.price,c.title,phone); await authFetch('/api/course-purchases',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({course_id:id})}); } };

// My Materials
async function loadMyMaterials() {
  const mats=await getMaterials({tutor_id:currentUser.id}); const list=document.getElementById('my-materials-list');
  if(!mats.length){list.innerHTML='<p>You haven\'t uploaded any materials yet.</p>';}
  else{ list.innerHTML=mats.map(m=>'<div class="card" style="margin-bottom:10px"><strong>'+m.title+'</strong> ('+m.type+') – '+formatPrice(m.price)+'<p>'+(m.description||'')+'</p>'+(m.file_url?'<a href="'+m.file_url+'" target="_blank">File</a>':'No file')+'<button class="btn-primary" onclick="editMat('+m.id+')" style="font-size:0.8rem"><i class="fas fa-edit"></i></button><button class="btn-primary" onclick="deleteMat('+m.id+')" style="font-size:0.8rem;background:#e11d48"><i class="fas fa-trash"></i></button></div>').join(''); }
}
window.editMat=async(id)=>{ const r=await fetch('/api/materials/'+id); const m=await r.json(); document.getElementById('edit-material-id').value=m.id; document.getElementById('mat-title').value=m.title; document.getElementById('mat-description').value=m.description; document.getElementById('mat-type').value=m.type; document.getElementById('mat-price').value=m.price; document.getElementById('material-form').style.display='block'; };
window.deleteMat=async(id)=>{ if(confirm('Delete?')){ await deleteMaterial(id); loadMyMaterials(); } };
function saveMat() {
  const id=document.getElementById('edit-material-id').value; const fd=new FormData();
  fd.append('title',document.getElementById('mat-title').value); fd.append('description',document.getElementById('mat-description').value);
  fd.append('type',document.getElementById('mat-type').value); fd.append('price',document.getElementById('mat-price').value);
  const file=document.getElementById('mat-file').files[0]; if(file)fd.append('file',file);
  if(id) updateMaterial(id,fd).then(()=>{document.getElementById('material-form').style.display='none';loadMyMaterials();}).catch(e=>alert(e.message));
  else createMaterial(fd).then(()=>{document.getElementById('material-form').style.display='none';loadMyMaterials();}).catch(e=>alert(e.message));
}
function cancelMat(){ document.getElementById('material-form').style.display='none'; }

// My Courses
async function loadMyCourses() {
  const courses=await getCourses(); const my=courses.filter(c=>c.tutor_id===currentUser.id); const list=document.getElementById('my-courses-list');
  if(!my.length){list.innerHTML='<p>No courses yet.</p>';}
  else{ list.innerHTML=my.map(c=>'<div class="card"><strong>'+c.title+'</strong> - '+formatPrice(c.price)+'<button onclick="editCourse('+c.id+')" class="btn-primary">Edit</button><button onclick="manageLessons('+c.id+')" class="btn-primary">Lessons</button><button onclick="deleteCourseHandler('+c.id+')" class="btn-primary" style="background:#e11d48">Delete</button></div>').join(''); }
}
window.editCourse=async(id)=>{ const c=await getCourseDetail(id); document.getElementById('edit-course-id').value=c.id; document.getElementById('course-title').value=c.title; document.getElementById('course-description').value=c.description; document.getElementById('course-price').value=c.price; document.getElementById('course-form').style.display='block'; };
window.deleteCourseHandler=async(id)=>{ if(confirm('Delete this course?')){ await deleteCourse(id); loadMyCourses(); } };
function saveCourse() {
  const id=document.getElementById('edit-course-id').value; const d={title:document.getElementById('course-title').value,description:document.getElementById('course-description').value,price:document.getElementById('course-price').value};
  if(id) updateCourse(id,d).then(()=>{document.getElementById('course-form').style.display='none';loadMyCourses();});
  else createCourse(d).then(()=>{document.getElementById('course-form').style.display='none';loadMyCourses();});
}
function cancelCourse(){ document.getElementById('course-form').style.display='none'; }

// Lessons management
window.manageLessons = async (courseId) => {
  window.currentCourseId = courseId;
  const course = await getCourseDetail(courseId);
  document.getElementById('lessons-editor').style.display = 'block';
  document.getElementById('lessons-course-title').textContent = course.title;
  document.getElementById('lessons-list').innerHTML = course.lessons.length
    ? course.lessons.map(l => '<div class="card"><strong>' + l.title + '</strong></div>').join('')
    : '<p>No lessons yet.</p>';
  const materials = await getMaterials({ tutor_id: currentUser.id });
  const sel = document.getElementById('lesson-material');
  sel.innerHTML = '<option value="">-- Select Material --</option>' + materials.map(m => '<option value="' + m.id + '">' + m.title + '</option>').join('');
};
function openLessonForm() {
  document.getElementById('lesson-form').style.display = 'block';
  document.getElementById('lesson-title').value = '';
  document.getElementById('lesson-description').value = '';
}
async function saveLesson() {
  const courseId = window.currentCourseId;
  if (!courseId) return alert('No course selected');
  const title = document.getElementById('lesson-title').value;
  const desc = document.getElementById('lesson-description').value;
  const materialId = document.getElementById('lesson-material').value || null;
  await addLesson(courseId, { title, description: desc, material_id: materialId, order_index: 0 });
  document.getElementById('lesson-form').style.display = 'none';
  alert('Lesson added!');
  manageLessons(courseId);
}

// Sessions, Live, Classes, Profile, Subscription (stubs that work)
async function loadSessionsPage() {
  if(currentUser.role==='tutor'){document.getElementById('schedule-form').style.display='none';}else{ document.getElementById('schedule-form').style.display='block'; const tutors=await getTutors(); const sel=document.getElementById('schedule-tutor'); sel.innerHTML='<option value="">-- Select Tutor --</option>'+tutors.map(t=>'<option value="'+t.id+'">'+t.name+'</option>').join(''); }
  const upcoming=await getUpcoming(); const cont=document.getElementById('my-sessions');
  if(!upcoming.length)cont.innerHTML='<p>No upcoming sessions.</p>';
  else cont.innerHTML=upcoming.map(s=>{ const other=currentUser.role==='student'?s.tutor?.name:s.student?.name; return '<div class="card"><strong>'+other+'</strong> – '+s.date+' '+s.time+'<br><a href="'+s.video_room_url+'" target="_blank">Join Room</a><button class="btn-primary" onclick="startVideoCall(\''+s.video_room_url+'\')" style="font-size:0.8rem;margin-left:5px">'+(currentUser.role==='tutor'?'Start Video Call':'Join Video Call')+'</button></div>'; }).join('');
  if(currentUser.role!=='tutor'){ document.getElementById('schedule-form').onsubmit=async e=>{ e.preventDefault(); const data=await schedule(document.getElementById('schedule-tutor').value,document.getElementById('schedule-date').value,document.getElementById('schedule-time').value); if(data.success){ loadSessionsPage(); } }; }
}
async function loadLivePage() {
  const sessions=await getLive(); const list=document.getElementById('live-sessions-list');
  if(!sessions.length){list.innerHTML='<p>No live sessions.</p>';return;}
  list.innerHTML=sessions.map(s=>'<div class="card"><strong>'+s.title+'</strong> by '+(s.tutor?.name||'Unknown')+'<p>'+new Date(s.scheduled_at).toLocaleString()+' - '+s.duration_minutes+' min</p><p>Price: '+formatPrice(s.price)+'</p><button class="btn-icon" onclick="buyWithMM('+s.id+',\'live\')" title="Buy Access"><i class="fas fa-ticket-alt"></i></button><button class="btn-icon" onclick="window.open(\''+s.meeting_link+'\',\'_blank\')" title="Join"><i class="fas fa-video"></i></button></div>').join('');
  if(currentUser.role==='tutor'){ document.getElementById('create-live-form').style.display='block'; document.getElementById('create-live-btn').onclick=async()=>{ const d={title:document.getElementById('live-title').value,description:document.getElementById('live-description').value,price:document.getElementById('live-price').value,scheduled_at:document.getElementById('live-scheduled').value,duration_minutes:document.getElementById('live-duration').value}; await createLive(d); loadLivePage(); document.getElementById('create-live-form').style.display='none'; }; }
}
async function loadClassesPage() {
  const list = document.getElementById('classes-list');
  if (!list) return;
  list.innerHTML = '<p>Loading classes...</p>';
  try {
    const classes = await getClasses();
    if (!classes || classes.length === 0) {
      list.innerHTML = '<p>No classes available yet.</p>';
    } else {
      list.innerHTML = classes.map(c => {
        const enrolled = c.enrollments && c.enrollments[0] ? c.enrollments[0].count : 0;
        return `<div class="card">
          <strong>${c.title}</strong> by ${c.tutor?.name || 'Unknown'}
          <p>${new Date(c.scheduled_at).toLocaleString()} - ${c.duration_minutes} min</p>
          <p>Price: ${formatPrice(c.price)} | Enrolled: ${enrolled}/${c.max_students}</p>
          <button class="btn-icon" onclick="viewClass(${c.id})" title="View"><i class="fas fa-eye"></i></button>
          <button class="btn-icon" onclick="enrollClass(${c.id})" title="Enroll"><i class="fas fa-user-plus"></i></button>
        </div>`;
      }).join('');
    }
  } catch (e) {
    list.innerHTML = '<p class="error">Failed to load classes.</p>';
  }

  // Show create form for tutors
  const form = document.getElementById('create-class-form');
  if (form && currentUser && currentUser.role === 'tutor') {
    form.style.display = 'block';
    const btn = document.getElementById('create-class-btn');
    if (btn) btn.setAttribute('onclick', 'window.createClassGlobal()');
  }
}
window.viewClass = async (id) => {
  try {
    const res = await fetch('/api/classes/' + id);
    const cls = await res.json();
    const detail = document.getElementById('class-detail');
    if (!detail) return;
    detail.innerHTML = `
      <h3>${cls.title}</h3>
      <p>${cls.description || ''}</p>
      <p><strong>Tutor:</strong> ${cls.tutor?.name || 'Unknown'}</p>
      <p>${new Date(cls.scheduled_at).toLocaleString()} - ${cls.duration_minutes} min</p>
      <p>Price: ${formatPrice(cls.price)} | Enrolled: ${cls.enrollments?.[0]?.count || 0}/${cls.max_students}</p>
      <button class="btn-primary" onclick="enrollClass(${cls.id})">Enroll</button>
      <button class="btn-primary" onclick="window.open('${cls.meeting_link}', '_blank')">Join Class</button>
      ${currentUser && currentUser.id === cls.tutor_id ? '<button class="btn-primary" onclick="loadMyFollowersForClass(${cls.id})" style="margin-top:5px"><i class="fas fa-user-plus"></i> Add Student</button>' : ''}
    `;
    detail.style.display = 'block';
  } catch (e) { alert('Error loading class details'); }
};
window.viewClass = async (id) => {
  try {
    const res = await fetch('/api/classes/' + id);
    const cls = await res.json();
    const detail = document.getElementById('class-detail');
    if (!detail) return;
    detail.innerHTML = `
      <h3>${cls.title}</h3>
      <p>${cls.description || ''}</p>
      <p><strong>Tutor:</strong> ${cls.tutor?.name || 'Unknown'}</p>
      <p>${new Date(cls.scheduled_at).toLocaleString()} - ${cls.duration_minutes} min</p>
      <p>Price: ${formatPrice(cls.price)} | Enrolled: ${cls.enrollments?.[0]?.count || 0}/${cls.max_students}</p>
      <button class="btn-primary" onclick="enrollClass(${cls.id})">Enroll</button>
      <button class="btn-primary" onclick="window.open('${cls.meeting_link}', '_blank')">Join Class</button>
      ${currentUser && currentUser.id === cls.tutor_id ? '<button class="btn-primary" onclick="loadMyFollowersForClass(${cls.id})" style="margin-top:5px"><i class="fas fa-user-plus"></i> Add Student</button>' : ''}
    `;
    detail.style.display = 'block';
  } catch (e) { alert('Error loading class details'); }
};
function loadProfile() { document.getElementById('profile-info').innerHTML = '<p>Profile page works.</p>'; }
function loadSubscription() { document.getElementById('subscription-info').innerHTML = '<p>Subscription page works.</p>'; }

window.startVideoCall=function(rid){ showPage('video-call'); document.getElementById('room-input').value=rid; joinRoom(rid); };
window.buyWithMM=async(id,type)=>{ let price=0,title=''; if(type==='material'){ const m=await (await fetch('/api/materials/'+id)).json(); price=m.price; title=m.title; } else if(type==='live'){ const s=await getLive(); const f=s.find(x=>x.id==id); if(f){price=f.price;title=f.title;} } const phone=prompt(mobileMoneyPrompt(title,price)); if(phone) await mobilePay(price,title,phone); };

// Event delegation for buttons inside dynamic pages
document.getElementById('page-mymaterials').addEventListener('click',function(e){
  if(e.target.id==='add-material-btn'){ document.getElementById('material-form').style.display='block'; }
  else if(e.target.id==='manage-courses-btn'){ showPage('mycourses'); loadMyCourses(); }
  else if(e.target.id==='save-material'){ saveMat(); }
  else if(e.target.id==='cancel-material'){ cancelMat(); }
});
document.getElementById('page-mycourses').addEventListener('click',function(e){
  if(e.target.id==='create-course-btn'){ document.getElementById('course-form').style.display='block'; }
  else if(e.target.id==='save-course'){ saveCourse(); }
  else if(e.target.id==='cancel-course'){ cancelCourse(); }
});

// Static form bindings
document.getElementById('register-form').addEventListener('submit',async e=>{ e.preventDefault(); const d=await register(document.getElementById('reg-name').value,document.getElementById('reg-email').value,document.getElementById('reg-password').value,document.getElementById('reg-role').value); const msg=document.getElementById('register-message'); msg.textContent=d.success?'✅ Registered! Please login.':'❌ '+(d.error||'Error'); msg.className=d.success?'success':'error'; if(d.success)showPage('login'); });
document.getElementById('login-form').addEventListener('submit',async e=>{ e.preventDefault(); const d=await login(document.getElementById('login-email').value,document.getElementById('login-password').value); if(d.success){ currentUser=d.user; _accessToken=d.access_token; localStorage.setItem('tutorpro_token',d.access_token); updateUI(); }else{ document.getElementById('login-message').textContent='❌ '+(d.error||'Login failed'); } });
document.getElementById('logout-btn').addEventListener('click',()=>{ currentUser=null;_accessToken=null;localStorage.removeItem('tutorpro_token');document.getElementById('top-bar').style.display='none';showPage('login'); });
document.getElementById('show-register').addEventListener('click',()=>showPage('register'));
document.getElementById('show-login').addEventListener('click',()=>showPage('login'));
document.getElementById('join-room-btn').addEventListener('click',()=>{ const rid=document.getElementById('room-input').value; if(rid)joinRoom(rid); });
document.getElementById('hangup-btn').addEventListener('click',hangUp);
document.getElementById('chat-send').addEventListener('click',()=>{ const inp=document.getElementById('chat-input'); if(inp.value.trim()){ socket.emit('message',{user:currentUser?.name||'Guest',text:inp.value.trim()}); inp.value=''; } });
document.getElementById('chat-input').addEventListener('keypress',e=>{ if(e.key==='Enter')document.getElementById('chat-send').click(); });

detectCountry();
updateUI();

// Global create class function
window.createClassGlobal = async () => {
  const data = {
    title: document.getElementById('class-title').value,
    description: document.getElementById('class-description').value,
    price: document.getElementById('class-price').value,
    scheduled_at: document.getElementById('class-scheduled').value,
    duration_minutes: document.getElementById('class-duration').value,
    max_students: document.getElementById('class-max-students').value
  };
  try {
    await createClass(data);
    alert('Class created!');
    document.getElementById('create-class-form').style.display = 'none';
    loadClassesPage(); // refresh list
  } catch (e) { alert('Error: ' + e.message); }
};
