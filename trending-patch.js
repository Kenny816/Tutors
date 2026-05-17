const fs = require('fs');
let server = fs.readFileSync('server.js', 'utf8');

// --- Materials: replace the 'popular' sort logic ---
const materialsTrending = `
  if (sort === 'popular') {
    // Trending = number of purchases in the last 7 days
    const sevenDaysAgo = new Date(Date.now() - 7 * 24 * 60 * 60 * 1000).toISOString();
    const { data: trendingIds, error: trendError } = await supabase
      .from('orders')
      .select('material_id, count(*)')
      .gte('created_at', sevenDaysAgo)
      .group('material_id')
      .order('count', { ascending: false })
      .limit(50);

    if (!trendError && trendingIds && trendingIds.length > 0) {
      const ids = trendingIds.map(t => t.material_id);
      query = query.in('id', ids);
      // Preserve the order of trendingIds
      const orderClause = ids.map(id => `'${id}'`).join(',');
      query = query.orderRaw(`array_position(array[${orderClause}], id)`);
    } else {
      // Fallback: sort by newest
      query = query.order('created_at', { ascending: false });
    }
  }
`;

// Replace the existing 'popular' block
server = server.replace(
  /if \(sort === 'popular'\) \{[\s\S]*?\n\s*\}/,
  materialsTrending
);

// --- Courses: same approach ---
const coursesTrending = `
  if (sort === 'popular') {
    const sevenDaysAgo = new Date(Date.now() - 7 * 24 * 60 * 60 * 1000).toISOString();
    const { data: trendingIds, error: trendError } = await supabase
      .from('course_purchases')
      .select('course_id, count(*)')
      .gte('created_at', sevenDaysAgo)
      .group('course_id')
      .order('count', { ascending: false })
      .limit(50);

    if (!trendError && trendingIds && trendingIds.length > 0) {
      const ids = trendingIds.map(t => t.course_id);
      query = query.in('id', ids);
      const orderClause = ids.map(id => `'${id}'`).join(',');
      query = query.orderRaw(`array_position(array[${orderClause}], id)`);
    } else {
      query = query.order('created_at', { ascending: false });
    }
  }
`;

server = server.replace(
  /if \(sort === 'popular'\) \{[\s\S]*?\n\s*\}/,
  coursesTrending
);

fs.writeFileSync('server.js', server);
console.log('Trending algorithm patched into server.js');
