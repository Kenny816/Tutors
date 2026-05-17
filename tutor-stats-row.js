const fs = require('fs');
let app = fs.readFileSync('public/app.js', 'utf8');

// Replace the part after the centered details div and before the first <hr> 
// Currently we have: </div><hr> then Bio/Achievements etc. We'll insert stats cards right after the details div.
// The details div ends with: </div><hr>
// We'll replace that with a stats row followed by <hr>

app = app.replace(
  /<\/div><hr>\s*<h3>Published Materials[\s\S]*?<\/div>'/,
  `</div>
    <div class="stats-grid" style="margin-bottom:20px">
      <div class="stat-card"><i class="fas fa-box"></i><h2>${data.materialCount}</h2><p>Total Materials</p></div>
      <div class="stat-card"><i class="fas fa-chart-line"></i><h2>${data.salesCount}</h2><p>Total Sales</p></div>
      <div class="stat-card"><i class="fas fa-graduation-cap"></i><h2>${data.courses.length}</h2><p>Courses</p></div>
      <div class="stat-card"><i class="fas fa-video"></i><h2>${data.liveSessions.length}</h2><p>Live Sessions</p></div>
    </div>
    <hr>
    <h3>Published Materials (Total: ${data.materialCount}, Sales: ${data.salesCount})</h3>
    <div class="grid-list">${data.materials.length ? data.materials.map(m => '<div class="card"><strong>' + m.title + '</strong> (' + m.type + ') - ' + formatPrice(m.price) + (m.file_url ? ' <a href="' + m.file_url + '" target="_blank">View</a>' : '') + '</div>').join('') : '<p>No materials published.</p>'}</div>`
);

fs.writeFileSync('public/app.js', app);
console.log('Stats row added to tutor profile.');
