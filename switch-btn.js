const fs = require('fs');
let app = fs.readFileSync('public/app.js', 'utf8');

// 1. Add switch button to the dashboard profile card (next to name)
app = app.replace(
  /profileCard\.innerHTML = '<div style="display:flex; gap:15px; align-items:center; flex-wrap:wrap">' \+ avatar \+ '<div>' \+[\s\S]*?<\/div><\/div>';/,
  function(match) {
    // Insert the switch button after the name/role line but before closing the inner div
    return match.replace(
      '(' + profile.role + ')</span></h3>' + bio + subjects,
      '(' + profile.role + ')</span></h3>' +
      '<button class="btn-primary" id="switch-account-dash" onclick="toggleRole()" style="font-size:0.8rem; margin-top:5px"><i class="fas fa-exchange-alt"></i> Switch to ' + (profile.role === 'tutor' ? 'Student' : 'Tutor') + '</button>' +
      bio + subjects
    );
  }
);

// 2. Also ensure the profile page switch button stays; it's already in loadProfile.
// No change needed there.

fs.writeFileSync('public/app.js', app);
console.log('Switch button added to dashboard.');
