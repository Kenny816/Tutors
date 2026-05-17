const fs = require('fs');
let app = fs.readFileSync('public/app.js', 'utf8');

// 1. Replace the delete button in the course card with a direct inline function
// The old pattern: <button onclick="deleteCourse(${c.id})" ...>Delete</button>
app = app.replace(
  /<button onclick="deleteCourse\(\$\{c\.id\}\)" class="btn-primary" style="background:#e11d48">Delete<\/button>/g,
  `<button class="btn-primary" style="background:#e11d48" onclick="(async function(){
    if(!confirm('Delete this course?')) return;
    try {
      const res = await authFetch('/api/courses/${c.id}', { method: 'DELETE' });
      if(res.success){ alert('Course deleted.'); loadMyCourses(); }
      else alert('Error: ' + (res.error || 'Unknown'));
    } catch(e) { alert('Error: ' + e.message); }
  })()"><i class="fas fa-trash"></i> Delete</button>`
);

fs.writeFileSync('public/app.js', app);
console.log('Delete button fixed with inline function.');
