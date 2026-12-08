// Pies and doughnuts (RT::Extension::ExternalChart) of rank, series and
// values data: rank and series data a ring per label (one ring for a single
// period), a wedge per rank or series value in the same colour in every
// ring, the "other" rows a grey wedge; values data a ring per column, as
// Chart.js draws it, with its "other" label a grey wedge. labels and series
// the same column is drawn as a values chart, as the server does.
// The chart data is made by the module's own _ToChart (RT stubbed, no
// database), and drawn in a browser by RT's own Chart.js and colour scheme
// plugin (from RTPATH) with this extension's external-chart.js. No running
// RT is needed.
//
//   RTPATH=/opt/rt6 node claude-tests/pie.js
//
// CHROME: a browser binary (default Playwright's Chromium).
'use strict';
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');
const { chromium } = require('playwright');

const RTPATH = (process.env.RTPATH || '/opt/rt').replace(/\/+$/, '');
const REPO = path.resolve(__dirname, '..');
let fails = 0;
const ok = (cond, label, detail) => { console.log(`${cond ? 'PASS' : 'FAIL'} ${label}${!cond && detail !== undefined ? '  ' + JSON.stringify(detail).slice(0, 600) : ''}`); if (!cond) fails++; };
const J = JSON.stringify;

// ---------------------------------------------------------------- the data, from _ToChart
const perl = `
use strict; use warnings; use JSON;
{ package RT; no warnings 'once'; sub AddJavaScript {} sub AddStyleSheets {} my $l = bless {}, 'RT::L'; sub Logger { $l } sub Config { bless {}, 'RT::C' }
  package RT::C; our $AUTOLOAD; sub AUTOLOAD { return } sub DESTROY {}
  package RT::L; for my $lv (qw(debug info notice warning error crit)) { no strict 'refs'; *$lv = sub {} } }
require RT::Extension::ExternalChart;
my $loc = sub { my ( $s, @a ) = @_; $s =~ s/\\[_1\\]/$a[0]/; $s };
# Eleven rows: ten SKUs and an "all others" row, the largest.
my @rows = ( ( map { [ "SKU$_", 100 - 7 * $_, "About SKU$_" ] } 1 .. 10 ), [ 'AllOtherSKUs', 120, 'Everything else' ] );
my %other = ( other => qr/^AllOther/, other_label => 'All other SKUs' );
# As the server draws it: a definition with labels and series the same column as a values chart.
my $chart = sub { RT::Extension::ExternalChart::_ToChart( ( RT::Extension::ExternalChart::_AsValues( $_[0] ) )[0], $_[1], $loc, 'pie-test' ) };
# Several rings: three months, each with its own top SKUs and an "all others" row; March has three SKUs.
my @months = (
    [ '2026-01', [ A => 50, 'A in Jan' ], [ B => 30, 'B in Jan' ], [ C => 20 ], [ D => 10 ], [ AllOther => 40 ] ],
    [ '2026-02', [ B => 60, 'B in Feb' ], [ E => 25 ], [ A => 15 ], [ C => 5 ], [ AllOther => 70 ] ],
    [ '2026-03', [ F => 45 ], [ A => 35 ], [ B => 12 ], [ AllOther => 30 ] ],
);
my @month_rows = map { my ( $m, @s ) = @$_; map { { period => $m, sku => $_->[0], n => $_->[1], d => $_->[2] } } @s } @months;
my %by_month = ( labels => 'period', series => 'sku', value => 'n' );
my %months = (
    'months-rank-other'    => $chart->( { %by_month, rank => 1, description => 'd', %other }, \\@month_rows ),
    'months-rank-no-other' => $chart->( { %by_month, rank => 1 }, \\@month_rows ),
    'months-series'        => $chart->( { %by_month }, \\@month_rows ),
);
my %out = (
    # A wedge per row: labels => the series column (drawn as a values chart).
    'by-row'          => $chart->( { labels => 'sku', series => 'sku', value => 'n', rank => 1, description => 'd', %other },
                                   [ map { { sku => $_->[0], n => $_->[1], d => $_->[2] } } @rows ] ),
    'by-row-no-other' => $chart->( { labels => 'sku', series => 'sku', value => 'n', rank => 1 },
                                   [ map { { sku => $_->[0], n => $_->[1] } } @rows ] ),
    # One label (the period), the SKUs as the series.
    'one-period'      => $chart->( { labels => 'period', series => 'sku', value => 'n', rank => 1, description => 'd', %other },
                                   [ map { { period => '2026-Q1', sku => $_->[0], n => $_->[1], d => $_->[2] } } @rows ] ),
    'one-period-no-other' => $chart->( { labels => 'period', series => 'sku', value => 'n', rank => 1 },
                                   [ map { { period => '2026-Q1', sku => $_->[0], n => $_->[1] } } @rows ] ),
    %months,
    # Two values columns: two rings, a wedge per label (as Chart.js draws them).
    'two-columns'     => $chart->( { labels => 'sku', values => [ { column => 'a', label => 'January' }, { column => 'b', label => 'February' } ] },
                                   [ map { { sku => "SKU$_", a => $_, b => 2 * $_ } } 1 .. 3 ] ),
    # Values with other: two "all others" labels (Jan, Feb) added up into one, last.
    'values-other'    => $chart->( { labels => 'sku', values => [ { column => 'a', label => 'January' }, { column => 'b', label => 'February' } ], %other },
                                   [ { sku => 'AllOtherJan', a => 7, b => 1 }, ( map { { sku => "SKU$_", a => $_, b => 2 * $_ } } 1 .. 3 ), { sku => 'AllOtherFeb', a => 3, b => 4 } ] ),
);
print JSON->new->canonical->encode( \\%out );
`;
const data = JSON.parse(execFileSync('perl', [`-I${REPO}/lib`, '-e', perl]).toString());

ok(data['by-row'].layout === 'values' && data['by-row'].datasets.length === 1 && data['by-row'].other_index === 10 && data['one-period'].datasets.length === 11,
  '0. the server\'s data: labels and series the same column is a values chart (one dataset, other the last label); a one-period chart 11 rank datasets',
  { layout: data['by-row'].layout, sets: data['by-row'].datasets.map(d => d.label), other: data['by-row'].other_index });
ok(J(['months-rank-other', 'months-series', 'two-columns'].map(k => data[k].layout)) === J(['rank', 'series', 'values']), '0a. ... each says its layout (rank, series, values)',
  ['months-rank-other', 'months-series', 'two-columns'].map(k => data[k].layout));
ok(J(data['values-other'].labels) === J(['SKU1', 'SKU2', 'SKU3', 'All other SKUs']) && data['values-other'].other_index === 3
   && J(data['values-other'].datasets.map(d => d.data)) === J([[1, 2, 3, 10], [2, 4, 6, 5]]),
  '0b. values with other: the matching labels added up into one, named other_label, last', data['values-other']);

// ---------------------------------------------------------------- the page
const charts = [
  ['by-row', 'pie'], ['by-row-no-other', 'pie'], ['one-period', 'pie'], ['one-period-no-other', 'pie'],
  ['by-row-doughnut', 'doughnut', 'by-row'], ['two-columns', 'pie'], ['by-row-bar', 'bar', 'by-row'],
  ['months-rank-other', 'pie'], ['months-rank-no-other', 'pie'], ['months-series', 'pie'],
  ['months-doughnut', 'doughnut', 'months-rank-other'], ['months-bar', 'bar', 'months-rank-other'],
  ['no-layout', 'pie'], ['no-layout-bar', 'bar', 'no-layout'], ['reload-no-layout', 'pie', 'months-rank-other'],
  ['values-other', 'pie'], ['values-other-bar', 'bar', 'by-row'], ['values-other-bars', 'bar', 'values-other'], ['reload-warnings', 'pie', 'by-row'],
  // The legend beside the pie (Legend => right / left) or under it, in a box much wider than tall.
  ['side-right', 'pie', 'months-rank-other', { legend: 'right' }], ['side-left', 'doughnut', 'months-rank-other', { legend: 'left' }],
  ['side-bottom', 'pie', 'months-rank-other', { legend: 'bottom' }],
];
// Rank data without a layout: an error, whatever the chart type.
data['no-layout'] = Object.assign({}, data['months-rank-other']); delete data['no-layout'].layout;
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'externalchart-pie-'));
for (const [from, to] of [[`${RTPATH}/share/static/js/chart.min.js`, 'chart.min.js'],
                          [`${RTPATH}/share/static/js/chartjs-plugin-colorschemes.min.js`, 'colorschemes.js'],
                          [`${REPO}/static/js/external-chart.js`, 'external-chart.js']]) fs.copyFileSync(from, path.join(dir, to));
fs.writeFileSync(path.join(dir, 'page.html'), `<!doctype html><html><head><meta charset="utf-8">
<script>window.RT = { Config: { WebPath: '' } };</script>
<script src="chart.min.js"></script><script src="colorschemes.js"></script><script src="external-chart.js"></script>
</head><body style="width:900px">
${charts.map(([id]) => `<div class="external-chart-box" id="${id}"><form id="${id}-form"><input name="Start" value="2026-01-01"></form><div id="${id}-error" hidden></div><div id="${id}-warning" hidden><button type="button" class="external-chart-warning-close">x</button><span class="external-chart-warning-text"></span></div><div class="chart" style="position:relative;height:320px"><canvas id="${id}-canvas"></canvas></div></div>`).join('\n')}
<script>
// The helper's answer to a reload: the same data without its layout.
var noLayout = ${J(data['no-layout'])};
var reply = noLayout;
window.fetch = function () { return Promise.resolve({ ok: true, status: 200, json: function () { return Promise.resolve(JSON.parse(JSON.stringify(reply))); } }); };
var all = ${J(data)};
var base = { height: 320, refresh: 0, segmentLabels: false, linesOff: [], numberFormat: {}, scheme: 'brewer.Paired12', messages: { unreadable: 'x' }, stacked: false };
${J(charts)}.forEach(function (c) {
  ExternalChart.init(Object.assign({}, base, { id: c[0], chart: c[0], type: c[1], data: JSON.parse(JSON.stringify(all[c[2] || c[0]])) }, c[3] || {}));
});
</script></body></html>`);

(async () => {
  const b = await chromium.launch(Object.assign({ args: ['--no-sandbox'] }, process.env.CHROME ? { executablePath: process.env.CHROME } : {}));
  try {
    const page = await b.newPage({ viewport: { width: 900, height: 5600 } });
    const errors = []; page.on('pageerror', e => errors.push(e.message));
    await page.goto('file://' + path.join(dir, 'page.html'));
    await page.waitForFunction(n => [...document.querySelectorAll('canvas')].filter(c => Chart.getChart(c)).length === n, charts.length);
    await page.waitForTimeout(800);

    // What Chart.js drew: rings (datasets), wedges, their labels and colours, and the tooltip of each.
    const drawn = id => page.evaluate(id => {
      const c = Chart.getChart(id + '-canvas');
      const tip = c.options.plugins.tooltip.callbacks;
      const wedges = [];
      c.data.datasets.forEach((ds, d) => c.getDatasetMeta(d).data.forEach((arc, i) => {
        if (!(arc.circumference > 1e-6)) return;
        const ctx = { dataset: ds, dataIndex: i, label: c.data.labels[i], parsed: ds.data[i] };
        const title = tip.title ? tip.title([Object.assign({ chart: c }, ctx)]) : '';
        wedges.push({ label: c.data.labels[i], value: ds.data[i], colour: arc.options.backgroundColor, ring: d, ringLabel: ds.label,
                      radius: Math.round(arc.outerRadius),
                      tooltip: (title ? title + ' | ' : '') + [tip.label(ctx)].concat(tip.afterLabel(ctx) || []).join(' / ') });
      }));
      return { rings: c.data.datasets.length, ringLabels: c.data.datasets.map(ds => ds.label), wedges,
               legend: c.legend.legendItems.map(x => ({ text: x.text, colour: x.fillStyle })) };
    }, id);

    // ------------------------------------------------ labels and series the same column (a values chart)
    let d = await drawn('by-row');
    const other = d.wedges.find(w => w.label === 'All other SKUs');
    ok(d.rings === 1 && d.wedges.length === 11, '1. labels and series the same column (a values chart), with other: one ring of 11 wedges', { rings: d.rings, wedges: d.wedges.length });
    ok(other && other.value === 120 && other.colour === '#c8c8c8', '2. ... the row matching other is a grey wedge named other_label, with its value', other);
    const colours = d.wedges.filter(w => w !== other).map(w => w.colour);
    ok(new Set(colours).size === 10 && !colours.includes('#c8c8c8'), '3. ... the ten others each their own colour from the scheme', colours);
    ok(J(d.legend.map(x => x.text)) === J(['SKU1', 'SKU2', 'SKU3', 'SKU4', 'SKU5', 'SKU6', 'SKU7', 'SKU8', 'SKU9', 'SKU10', 'All other SKUs'])
       && d.legend[10].colour === '#c8c8c8', '4. ... the legend lists the wedges, "All other SKUs" last and grey', d.legend);
    ok(d.wedges.find(w => w.label === 'SKU3').tooltip === 'SKU3: 79 / About SKU3' && other.tooltip === 'All other SKUs: 120' && d.wedges.every(w => w.ringLabel === 'n'),
      '5. ... tooltips: the name, the value and the row\'s description (none for other, as documented)', d.wedges.map(w => w.tooltip));

    d = await drawn('by-row-no-other');
    ok(d.rings === 1 && d.wedges.length === 11 && d.legend[10].text === 'AllOtherSKUs' && !d.wedges.some(w => w.colour === '#c8c8c8'),
      '6. without other: as before (one ring, 11 wedges, the "all others" row a SKU like the rest)', d);

    // ------------------------------------------------ one period, the SKUs as the series
    d = await drawn('one-period');
    const other2 = d.wedges.find(w => w.label === 'All other SKUs');
    ok(d.rings === 1 && d.wedges.length === 11, '7. one period, with other: one ring of 11 wedges (not 11 rings)', { rings: d.rings, wedges: d.wedges.length });
    ok(J(d.wedges.map(w => w.label)) === J(['SKU1', 'SKU2', 'SKU3', 'SKU4', 'SKU5', 'SKU6', 'SKU7', 'SKU8', 'SKU9', 'SKU10', 'All other SKUs']),
      '8. ... a wedge per SKU, named after it (not the rank), then "All other SKUs"', d.wedges.map(w => w.label));
    ok(other2 && other2.colour === '#c8c8c8' && other2.tooltip === 'All other SKUs: 120' && d.wedges[2].tooltip === 'SKU3: 79 / About SKU3',
      '9. ... the other wedge grey; tooltips with names and descriptions', d.wedges.map(w => [w.colour, w.tooltip]));
    d = await drawn('one-period-no-other');
    ok(d.rings === 1 && d.wedges.length === 11 && d.wedges[0].label === 'AllOtherSKUs' && d.wedges[0].value === 120,
      '10. ... without other: one ring of 11, the largest ("AllOtherSKUs") first like any rank', d.wedges.map(w => w.label));

    // ------------------------------------------------ the rest
    d = await drawn('by-row-doughnut');
    ok(d.rings === 1 && d.wedges.length === 11 && d.wedges.find(w => w.label === 'All other SKUs').colour === '#c8c8c8', '11. a doughnut: the same', d);
    d = await drawn('two-columns');
    ok(d.rings === 2 && d.wedges.length === 6, '12. two values columns: two rings, as before (not merged)', { rings: d.rings, wedges: d.wedges.length });
    d = await drawn('by-row-bar');
    ok(d.rings === 1, '13. the same data as a bar chart: one dataset (a values chart)', d.rings);

    // ------------------------------------------------ several rings: three months
    const byRing = d => d.ringLabels.map((l, r) => d.wedges.filter(w => w.ring === r));
    const colourOf = (d, label) => [...new Set(d.wedges.filter(w => w.label === label).map(w => w.colour))];
    d = await drawn('months-rank-other');
    let rings = byRing(d);
    ok(d.rings === 3 && J(d.ringLabels) === J(['2026-01', '2026-02', '2026-03']), '16. three months, ranked, with other: a ring per month (January outermost)', d.ringLabels);
    ok(new Set(d.wedges.filter(w => w.ring === 0).map(w => w.radius)).size === 1 && rings[0][0].radius > rings[1][0].radius && rings[1][0].radius > rings[2][0].radius,
      '17. ... drawn as rings, one inside the next', rings.map(r => r[0].radius));
    ok(J(d.legend.map(x => x.text)) === J(['#1', '#2', '#3', '#4', 'All other SKUs']), '18. ... the legend: the ranks, then "All other SKUs"', d.legend.map(x => x.text));
    ok(J(rings.map(r => r.map(w => w.value))) === J([[50, 30, 20, 10, 40], [60, 25, 15, 5, 70], [45, 35, 12, 30]]),
      '19. ... each ring the month\'s values by rank, then other (March has no #4: no wedge)', rings.map(r => r.map(w => w.value)));
    ok(rings.every(r => r.find(w => w.label === 'All other SKUs').colour === '#c8c8c8'), '20. ... "All other SKUs" a grey wedge in every ring', rings.map(r => r.map(w => w.colour)));
    ok(['#1', '#2', '#3', '#4'].every(l => colourOf(d, l).length === 1) && new Set(['#1', '#2', '#3', '#4'].map(l => colourOf(d, l)[0])).size === 4
       && d.legend.every(x => J(colourOf(d, x.text)) === J([x.colour])), '21. ... each rank one colour in every ring, as in the legend', d.legend);
    ok(rings[1][0].tooltip === '2026-02 | B: 60 / B in Feb' && rings[0][0].tooltip === '2026-01 | A: 50 / A in Jan' && rings[2][0].tooltip === '2026-03 | F: 45'
       && rings[1].find(w => w.label === 'All other SKUs').tooltip === '2026-02 | All other SKUs: 70',
      '22. ... tooltips: the month, then that month\'s SKU at that rank, its value and description', rings.map(r => r.map(w => w.tooltip)));

    d = await drawn('months-rank-no-other');
    rings = byRing(d);
    ok(d.rings === 3 && J(d.legend.map(x => x.text)) === J(['#1', '#2', '#3', '#4', '#5']) && !d.wedges.some(w => w.colour === '#c8c8c8'),
      '23. three months, ranked, without other: a ring per month, the ranks #1-#5, no grey', d.legend.map(x => x.text));
    ok(rings[1][0].tooltip === '2026-02 | AllOther: 70' && J(rings.map(r => r.length)) === J([5, 5, 4]),
      '24. ... the "all others" rows ranked like any SKU (February\'s #1)', rings.map(r => r.map(w => w.tooltip)));

    d = await drawn('months-series');
    rings = byRing(d);
    ok(d.rings === 3 && J(d.legend.map(x => x.text)) === J(['A', 'B', 'C', 'D', 'AllOther', 'E', 'F']), '25. three months, a dataset per SKU (series): a ring per month, a wedge per SKU', d.legend.map(x => x.text));
    ok(d.legend.every(x => J(colourOf(d, x.text)) === J([x.colour])) && new Set(d.legend.map(x => x.colour)).size === 7,
      '26. ... each SKU one colour in every ring, as in the legend', d.legend);
    ok(J(rings.map(r => r.map(w => w.label))) === J([['A', 'B', 'C', 'D', 'AllOther'], ['A', 'B', 'C', 'AllOther', 'E'], ['A', 'B', 'AllOther', 'F']])
       && rings[2].find(w => w.label === 'F').tooltip === '2026-03 | F: 45', '27. ... a month without a SKU has no wedge for it; tooltips the month and SKU',
      rings.map(r => r.map(w => w.label)));

    d = await drawn('two-columns');
    rings = byRing(d);
    ok(J(d.ringLabels) === J(['January', 'February']) && J(d.legend.map(x => x.text)) === J(['SKU1', 'SKU2', 'SKU3'])
       && J(rings.map(r => r.map(w => w.value))) === J([[1, 2, 3], [2, 4, 6]]), '28. two values columns: a ring per column, a wedge per label (unchanged)', d);
    ok(d.legend.every(x => J(colourOf(d, x.text)) === J([x.colour])) && rings[1][1].tooltip === 'February | SKU2: 4',
      '29. ... each label one colour in both rings, as in the legend; the tooltip names the ring', rings.map(r => r.map(w => [w.colour, w.tooltip])));

    d = await drawn('months-doughnut');
    ok(d.rings === 3 && d.wedges.filter(w => w.colour === '#c8c8c8').length === 3, '30. a doughnut of the same: three rings, a grey other in each', d.rings);
    d = await drawn('months-bar');
    ok(d.rings === 5 && J(d.ringLabels) === J(['#1', '#2', '#3', '#4', 'All other SKUs']), '31. the same data as a bar chart: its datasets unchanged', d.ringLabels);

    // ------------------------------------------------ values charts with other
    d = await drawn('values-other');
    rings = byRing(d);
    ok(d.rings === 2 && J(d.legend.map(x => x.text)) === J(['SKU1', 'SKU2', 'SKU3', 'All other SKUs']) && d.legend[3].colour === '#c8c8c8'
       && rings.every(r => r[3].label === 'All other SKUs' && r[3].colour === '#c8c8c8'),
      '34. two values columns with other: a ring per column, "All other SKUs" the last wedge, grey in both rings and the legend', { legend: d.legend, rings: rings.map(r => r.map(w => w.colour)) });
    ok(d.legend.every(x => J(colourOf(d, x.text)) === J([x.colour])) && new Set(d.legend.slice(0, 3).map(x => x.colour)).size === 3,
      '35. ... the other labels each one colour in both rings, as in the legend', d.legend);
    ok(rings[0][3].tooltip === 'January | All other SKUs: 10' && rings[1][3].value === 5, '36. ... its value the matching rows added up (7 + 3, 1 + 4)', rings.map(r => r[3]));
    const bars = id => page.evaluate(id => { const c = Chart.getChart(id + '-canvas');
      return c.data.datasets.map((ds, i) => c.getDatasetMeta(i).data.map(b => b.options.backgroundColor)); }, id);
    let bb = await bars('values-other-bar');
    ok(bb.length === 1 && bb[0][10] === '#c8c8c8' && !bb[0].slice(0, 10).includes('#c8c8c8') && new Set(bb[0].slice(0, 10)).size === 10,
      '37. one values column as bars, with other: the other bar grey, the rest the scheme\'s colours', bb);
    bb = await bars('values-other-bars');
    ok(bb.length === 2 && bb.every(ds => new Set(ds).size === 1 && ds[0] !== '#c8c8c8'), '38. two values columns as bars: each dataset its own colour (other just the last label)', bb);

    // ------------------------------------------------ warnings
    const warningOf = id => page.evaluate(id => { const e = document.getElementById(id + '-warning'); return e.hidden ? null : e.querySelector('.external-chart-warning-text').textContent; }, id);
    ok(await warningOf('reload-warnings') === null, '39. no warnings in the data: none shown');
    await page.evaluate(() => { reply = Object.assign({}, all['by-row'], { warnings: ['first warning', 'second warning'] });
      document.getElementById('reload-warnings-form').dispatchEvent(new Event('change')); });
    await page.waitForFunction(() => !document.getElementById('reload-warnings-warning').hidden);
    await page.waitForTimeout(1200);   // the redraw's animation
    ok(await warningOf('reload-warnings') === 'first warning\nsecond warning' && (await drawn('reload-warnings')).wedges.length === 11,
      '40. a reload with warnings: shown in the box, one per line, and the chart drawn', await warningOf('reload-warnings'));
    await page.evaluate(() => { reply = all['by-row']; document.getElementById('reload-warnings-form').dispatchEvent(new Event('change')); });
    await page.waitForFunction(() => document.getElementById('reload-warnings-warning').hidden);
    ok(await warningOf('reload-warnings') === null, '41. ... and gone with the next reload without them');
    // The close button: hidden for the rest of the page view, reloads with warnings included.
    const reloadWith = async w => { await page.evaluate(w => { reply = Object.assign({}, all['by-row'], w ? { warnings: w } : {});
      document.getElementById('reload-warnings-form').dispatchEvent(new Event('change')); }, w);
      await page.waitForTimeout(1200); };
    await reloadWith(['a warning']);
    ok(await warningOf('reload-warnings') === 'a warning', '42. warnings shown again by a reload with them');
    await page.click('#reload-warnings-warning .external-chart-warning-close');
    ok(await warningOf('reload-warnings') === null && (await drawn('reload-warnings')).wedges.length === 11, '43. the close button hides them; the chart stays');
    await reloadWith(['a warning', 'another']);
    ok(await warningOf('reload-warnings') === null && (await drawn('reload-warnings')).wedges.length === 11,
      '44. ... and a reload with warnings doesn\'t bring them back (the rest of the page view)', await warningOf('reload-warnings'));
    await page.evaluate(() => window.scrollTo(0, 0));   // page.click scrolled; the legend clicks below use viewport positions
    await page.evaluate(() => { reply = noLayout; });

    // Data without a layout: the box's "unreadable" message, nothing drawn.
    const errorOf = id => page.evaluate(id => { const e = document.getElementById(id + '-error'); return e.hidden ? null : e.textContent; }, id);
    for (const id of ['no-layout', 'no-layout-bar']) {
      d = await drawn(id);
      ok(await errorOf(id) === 'x' && d.rings === 0 && d.wedges.length === 0,
        `31${id === 'no-layout' ? 'a. a pie' : 'b. a bar chart'} of data without a layout (first draw): an error, nothing drawn`, { error: await errorOf(id), rings: d.rings });
    }
    ok(await errorOf('reload-no-layout') === null && (await drawn('reload-no-layout')).rings === 3, '31c. a good first draw: no error, three rings');
    await page.evaluate(() => document.getElementById('reload-no-layout-form').dispatchEvent(new Event('change')));
    await page.waitForFunction(() => !document.getElementById('reload-no-layout-error').hidden);
    d = await drawn('reload-no-layout');
    ok(await errorOf('reload-no-layout') === 'x' && d.rings === 3, '31d. ... a reload answered without a layout: an error, the chart left as it was', { error: await errorOf('reload-no-layout'), rings: d.rings });

    // "All other SKUs" in a several-ring pie's legend: a click hides it in every ring.
    {
      const at = await page.evaluate(() => { const c = Chart.getChart('months-rank-other-canvas'), i = c.legend.legendItems.findIndex(x => x.text === 'All other SKUs'),
        h = c.legend.legendHitBoxes[i], r = c.canvas.getBoundingClientRect(); return { x: r.left + h.left + h.width / 2, y: r.top + h.top + h.height / 2 }; });
      await page.mouse.click(at.x, at.y); await page.waitForTimeout(1200);
      d = await drawn('months-rank-other');
      ok(!d.wedges.some(w => w.label === 'All other SKUs') && d.rings === 3, '32. clicking "All other SKUs" in its legend hides it in every ring', d.wedges.map(w => w.label));
    }

    // A click on "All other SKUs" in the legend hides that wedge only.
    const hit = await page.evaluate(() => { const c = Chart.getChart('by-row-canvas'), i = c.legend.legendItems.findIndex(x => x.text === 'All other SKUs'),
      h = c.legend.legendHitBoxes[i], r = c.canvas.getBoundingClientRect(); return { x: r.left + h.left + h.width / 2, y: r.top + h.top + h.height / 2 }; });
    await page.mouse.click(hit.x, hit.y); await page.waitForTimeout(1200);
    d = await drawn('by-row');
    ok(d.wedges.length === 10 && !d.wedges.some(w => w.label === 'All other SKUs'), '14. clicking "All other SKUs" in the legend hides just that wedge', d.wedges.map(w => w.label));

    // ------------------------------------------------ compact: the legend beside the pie, not across the box
    const layout = id => page.evaluate(id => { const c = Chart.getChart(id + '-canvas'), arc = c.getDatasetMeta(0).data[0];
      const hits = c.legend.legendHitBoxes;
      return { width: c.width, x: arc.x, r: arc.outerRadius, area: { left: c.chartArea.left, right: c.chartArea.right, top: c.chartArea.top, bottom: c.chartArea.bottom },
               legend: { left: c.legend.left, right: c.legend.right, top: c.legend.top, bottom: c.legend.bottom },
               // The entries as drawn (the legend's box has padding around them).
               entries: { left: Math.min(...hits.map(h => h.left)), right: Math.max(...hits.map(h => h.left + h.width)) } }; }, id);
    for (const [id, side] of [['side-right', 'right'], ['side-left', 'left']]) {
      const l = await layout(id);
      const gap = side === 'right' ? l.entries.left - (l.x + l.r) : (l.x - l.r) - l.entries.right;
      const before = side === 'right' ? (l.x - l.r) : l.entries.left, after = side === 'right' ? l.width - l.entries.right : l.width - (l.x + l.r);
      ok(gap >= 0 && gap <= 25 && Math.abs(before - after) <= 2 && Math.abs(2 * l.r - (l.area.bottom - l.area.top)) <= 2,
        `45. Legend => ${side}: its entries beside the pie (${Math.round(gap)}px apart), the pie and entries centred together in the box, the pie as large as the height allows`,
        { gap, before, after, l });
    }
    const lb = await layout('side-bottom');
    ok(Math.abs(lb.x - lb.width / 2) <= 2 && lb.legend.top >= lb.area.bottom, '46. Legend => bottom: unchanged (the pie centred, the legend under it)', lb);
    {
      await page.evaluate(() => document.getElementById('side-right').scrollIntoView());
      const at = await page.evaluate(() => { const c = Chart.getChart('side-right-canvas'), i = c.legend.legendItems.findIndex(x => x.text === 'All other SKUs'),
        h = c.legend.legendHitBoxes[i], r = c.canvas.getBoundingClientRect(); return { x: r.left + h.left + h.width / 2, y: r.top + h.top + h.height / 2 }; });
      const l = await layout('side-right');
      await page.mouse.click(at.x, at.y); await page.waitForTimeout(1200);
      d = await drawn('side-right');
      ok(at.x - (await page.evaluate(() => document.getElementById('side-right-canvas').getBoundingClientRect().left)) > l.x + l.r
         && !d.wedges.some(w => w.label === 'All other SKUs'),
        '47. ... its legend entries where they are drawn: clicking "All other SKUs" there hides it', { click: at, pieRight: l.x + l.r });
    }

    if (process.env.SHOT) await page.screenshot({ path: process.env.SHOT, fullPage: true });
    ok(errors.length === 0, '33. no JavaScript errors', errors);
  } finally {
    await b.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
  console.log(`\n${fails ? fails + ' failed' : 'all passed'}`);
  process.exit(fails ? 1 : 0);
})().catch(e => { console.log('CRASH', e.message.split('\n')[0]); process.exit(1); });
