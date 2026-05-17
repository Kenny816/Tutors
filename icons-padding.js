const fs = require('fs');
let app = fs.readFileSync('public/app.js', 'utf8');

// Replace the detail fields block (the part after the centered avatar/name, before <hr>)
app = app.replace(
  /<div style="text-align:left">\s*<p><strong>Subjects:<\/strong>[\s\S]*?<\/div><hr>/,
  `<div style="text-align:left; padding: 10px 0; line-height: 2">
      <p><i class="fas fa-book" style="margin-right:8px; color:#3b82f6; width:20px; text-align:center"></i> <strong>Subjects:</strong> ${p.subjects || 'Not specified'}</p>
      <p><i class="fas fa-certificate" style="margin-right:8px; color:#3b82f6; width:20px; text-align:center"></i> <strong>Qualifications:</strong> ${p.qualifications || 'Not specified'}</p>
      <p><i class="fas fa-briefcase" style="margin-right:8px; color:#3b82f6; width:20px; text-align:center"></i> <strong>Experience:</strong> ${p.experience_years || 0} years</p>
      <p><i class="fas fa-university" style="margin-right:8px; color:#3b82f6; width:20px; text-align:center"></i> <strong>Institution:</strong> ${p.institution || 'Not specified'}</p>
      <p><i class="fas fa-chalkboard-teacher" style="margin-right:8px; color:#3b82f6; width:20px; text-align:center"></i> <strong>Teaching Style:</strong> ${p.teaching_style || 'Not specified'}</p>
      <p><i class="fas fa-language" style="margin-right:8px; color:#3b82f6; width:20px; text-align:center"></i> <strong>Languages:</strong> ${p.languages || 'Not specified'}</p>
      <p><i class="fas fa-clock" style="margin-right:8px; color:#3b82f6; width:20px; text-align:center"></i> <strong>Hourly Rate:</strong> ${formatPrice(p.hourly_rate || 0)}</p>
      ${p.website ? `<p><i class="fas fa-globe" style="margin-right:8px; color:#3b82f6; width:20px; text-align:center"></i> <strong>Website:</strong> <a href="${p.website}" target="_blank">${p.website}</a></p>` : ''}
      ${p.social_links ? `<p><i class="fas fa-share-alt" style="margin-right:8px; color:#3b82f6; width:20px; text-align:center"></i> <strong>Social:</strong> ${p.social_links}</p>` : ''}
    </div><hr>`
);

fs.writeFileSync('public/app.js', app);
console.log('Icons and padding added to tutor profile.');
