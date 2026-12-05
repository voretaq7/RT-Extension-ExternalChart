// Bar and line charts (RT::Extension::ExternalChart) as drawn in a browser:
// stacked and grouped bars of ranked data with the "other" layer, segment
// labels, a values line chart on two value axes with their number formats,
// reference lines (drawn, tagged, in the legend, switched off and on, off
// from the start), the legend's positions, and the canvas titles with their
// "Show Titles" checkbox. The chart data and reference lines are made by the
// module's own code (_ToChart, _ToLines; RT stubbed, no database), and drawn
// by RT's own Chart.js and colour scheme plugin (from RTPATH) with this
// extension's JavaScript and annotation plugin. No running RT is needed.
//
//   RTPATH=/opt/rt6 node claude-tests/charts.js
//
// CHROME: a browser binary (default Playwright's Chromium). SHOT: a file
// to save a screenshot of the page to.
'use strict';
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');
const { chromium } = require('playwright');

const RTPATH = (process.env.RTPATH || '/opt/rt').replace(/\/+$/, '');
const REPO = path.resolve(__dirname, '..');
let fails = 0;
const ok = (cond, label, detail) => { console.log(`${cond ? 'PASS' : 'FAIL'} ${label}${!cond && detail !== undefined ? '  ' + JSON.stringify(detail).slice(0, 700) : ''}`); if (!cond) fails++; };
const J = JSON.stringify;

// ---------------------------------------------------------------- the data, from _ToChart and _ToLines
const perl = `
use strict; use warnings; use JSON;
{ package RT; no warnings 'once'; sub AddJavaScript {} sub AddStyleSheets {} my $l = bless {}, 'RT::L'; sub Logger { $l } sub Config { bless {}, 'RT::C' }
  package RT::C; our $AUTOLOAD; sub AUTOLOAD { return } sub DESTROY {}
  package RT::L; for my $lv (qw(debug info notice warning error crit)) { no strict 'refs'; *$lv = sub {} } }
require RT::Extension::ExternalChart;
my $loc = sub { my ( $s, @a ) = @_; $s =~ s/\\[_1\\]/$a[0]/; $s };
my $chart = sub {
    my ( $def, $rows ) = @_;
    my $r = RT::Extension::ExternalChart::_ToChart( $def, $rows, $loc, 'charts-test' );
    $r->{lines} = RT::Extension::ExternalChart::_ToLines( $def, $r, undef, {}, $loc, '2025-12-01', '2026-02-28' );
    return RT::Extension::ExternalChart::_Public($r);
};
# The README's returns: three months, a different top four each month, the "all others" rows.
my @returns = map { my ( $p, $s, $n ) = @$_; { period => $p, sku => $s, n => $n } } (
    [ '2025-12', 'OldSku1', 77 ], [ '2025-12', 'OldSku3', 50 ], [ '2025-12', 'OldSku2', 43 ], [ '2025-12', 'OldSku4', 42 ], [ '2025-12', 'AllOtherOldSkus', 67 ],
    [ '2026-01', 'SomeSKU1', 50 ], [ '2026-01', 'SomeSKU2', 22 ], [ '2026-01', 'SomeSKU3', 14 ], [ '2026-01', 'SomeSKU4', 8 ], [ '2026-01', 'AllOtherSKUs', 72 ],
    [ '2026-02', 'NewSKU9', 45 ], [ '2026-02', 'SomeSKU1', 31 ], [ '2026-02', 'SomeSKU3', 12 ], [ '2026-02', 'AllOtherSKUs', 58 ],
);
my %ranked = ( labels => 'period', series => 'sku', value => 'n', rank => 1, other => qr/^AllOther/, other_label => 'All other SKUs' );
# Shipments and an error rate (percent) per month, on two axes.
my @shipments = map { { period => $_->[0], shipments => $_->[1], rate => $_->[2] } }
    [ '2026-01', 9500, 0.45 ], [ '2026-02', 11200, 0.62 ], [ '2026-03', 13800, 1.17 ], [ '2026-04', 7600, 0.4 ];
print JSON->new->canonical->encode( {
    ranked => $chart->( { %ranked, lines => [ 'Monthly average' => { stat => 'mean', of => 'totals' },
                                              '90th percentile' => { stat => 'p90', of => 'totals', color => '#1F5FBFB3' },
                                              'Floor'           => { value => 20, hidden => 1 } ] }, \\@returns ),
    shipments => $chart->( { labels => 'period',
        values => [ { column => 'shipments', label => 'Shipments', color => '#1F78B4' },
                    { column => 'rate', label => 'Error rate', color => '#E6550D', axis => 'right' } ],
        lines => [ 'Average error rate' => { stat => 'mean', of => 'Error rate', color => '#E6550D80' },
                   'Target' => { value => 1, axis => 'right', color => '#CC0000B3' } ] }, \\@shipments ),
    single => $chart->( { labels => 'period', values => [ { column => 'shipments', label => 'Shipments' } ],
                          lines => [ 'Ten thousand' => 10000 ] }, \\@shipments ),
} );
`;
const data = JSON.parse(execFileSync('perl', [`-I${REPO}/lib`, '-e', perl]).toString());

// ---------------------------------------------------------------- the page: boxes like ExternalChartBox's
const base = { refresh: 0, segmentLabels: false, linesOff: false, numberFormat: { maximumFractionDigits: 0 }, scheme: 'brewer.Paired12',
               legend: 'bottom', axes: {}, messages: { unreadable: 'x', period: '%START% to %END%' } };
const boxes = [
  ['stacked',   { type: 'bar', stacked: true, segmentLabels: true }, 'ranked'],
  ['grouped',   { type: 'bar', stacked: false }, 'ranked'],
  ['linesoff',  { type: 'bar', stacked: true, linesOff: true }, 'ranked'],
  ['twoaxes',   { type: 'line', stacked: false,
                  axes: { left: { title: 'Shipments', numberFormat: { maximumFractionDigits: 0 }, beginAtZero: true },
                          right: { title: 'Error rate', numberFormat: { style: 'unit', unit: 'percent', maximumFractionDigits: 2 }, beginAtZero: true } } }, 'shipments'],
  ['single',    { type: 'bar', stacked: false }, 'single'],
  ['legend-top',   { type: 'bar', stacked: true, legend: 'top' }, 'ranked'],
  ['legend-left',  { type: 'bar', stacked: true, legend: 'left' }, 'ranked'],
  ['legend-right', { type: 'bar', stacked: true, legend: 'right' }, 'ranked'],
  ['titled',    { type: 'bar', stacked: true, titles: { text: 'Returns: top SKUs', show: true, start: '2025-12-01', end: '2026-02-28' } }, 'ranked', true],
];
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'externalchart-charts-'));
for (const [from, to] of [[`${RTPATH}/share/static/js/chart.min.js`, 'chart.min.js'],
                          [`${RTPATH}/share/static/js/chartjs-plugin-colorschemes.min.js`, 'colorschemes.js'],
                          [`${REPO}/static/js/chartjs-plugin-annotation.min.js`, 'annotation.js'],
                          [`${REPO}/static/js/external-chart.js`, 'external-chart.js']]) fs.copyFileSync(from, path.join(dir, to));
fs.writeFileSync(path.join(dir, 'page.html'), `<!doctype html><html><head><meta charset="utf-8">
<script>window.RT = { Config: { WebPath: '' } };</script>
<script src="chart.min.js"></script><script src="colorschemes.js"></script><script src="annotation.js"></script><script src="external-chart.js"></script>
<script>
// Every string drawn on a canvas, by canvas id (segment names, line tags, titles).
window.drawnText = {};
var fillText = CanvasRenderingContext2D.prototype.fillText;
CanvasRenderingContext2D.prototype.fillText = function (t) { var id = this.canvas.id; (drawnText[id] = drawnText[id] || []).push(String(t)); return fillText.apply(this, arguments); };
</script>
</head><body style="width:900px;font-family:sans-serif">
${boxes.map(([id, , , toggle]) => `<div class="external-chart-box" id="${id}">
  <div class="chart-wrapper"><div class="chart" style="position:relative;height:300px"><canvas id="${id}-canvas"></canvas></div></div>
  ${toggle ? `<input type="checkbox" id="${id}-titles" checked>` : ''}</div>`).join('\n')}
<script>
var all = ${J(data)}, base = ${J(base)};
${J(boxes)}.forEach(function (b) {
  ExternalChart.init(Object.assign({}, base, b[1], { id: b[0], chart: b[0], height: 300, data: JSON.parse(JSON.stringify(all[b[2]])) }));
});
</script></body></html>`);

(async () => {
  const b = await chromium.launch(Object.assign({ args: ['--no-sandbox'] }, process.env.CHROME ? { executablePath: process.env.CHROME } : {}));
  try {
    const page = await b.newPage({ viewport: { width: 900, height: 3400 } });
    const errors = []; page.on('pageerror', e => errors.push(e.message));
    await page.goto('file://' + path.join(dir, 'page.html'));
    await page.waitForFunction(n => [...document.querySelectorAll('canvas')].filter(c => Chart.getChart(c)).length === n, boxes.length);
    await page.waitForTimeout(1200);

    const chart = (id, fn, arg) => page.evaluate(([id, fn, arg]) => { const c = Chart.getChart(id + '-canvas'); return new Function('c', 'arg', 'return (' + fn + ')(c, arg)')(c, arg); }, [id, fn.toString(), arg]);
    // Per label, the visible datasets bottom to top, by their bars' pixel positions.
    const stackOrder = id => chart(id, c => c.data.labels.map((l, i) => c.data.datasets.map((ds, d) => ({ label: ds.label, meta: c.getDatasetMeta(d) }))
      .filter(x => !x.meta.hidden).map(x => ({ label: x.label, base: x.meta.data[i].base })).sort((a, b) => b.base - a.base).map(x => x.label)));
    const legend = id => chart(id, c => c.legend.legendItems.map(x => ({ text: x.text, hidden: !!x.hidden, dash: (x.lineDash || []).length > 0, colour: x.strokeStyle || x.fillStyle })));
    const clickLegend = async (id, text) => {
      const at = await chart(id, (c, t) => { const i = c.legend.legendItems.findIndex(x => x.text === t), h = c.legend.legendHitBoxes[i], r = c.canvas.getBoundingClientRect();
        return { x: r.left + h.left + h.width / 2, y: r.top + h.top + h.height / 2 }; }, text);
      await page.mouse.click(at.x, at.y); await page.waitForTimeout(1300);
    };
    const annotations = id => chart(id, c => Object.values(c.options.plugins.annotation.annotations).map(a => ({ value: a.value, scale: a.scaleID, display: a.display !== false, colour: a.borderColor })));
    const drawn = id => page.evaluate(id => (window.drawnText[id + '-canvas'] || []).slice(), id);
    const clearDrawn = () => page.evaluate(() => { window.drawnText = {}; });

    // ------------------------------------------------ stacked bars of ranked data
    let s = await stackOrder('stacked');
    ok(s.every(m => m[0] === 'All other SKUs' && m.slice(1).join() === (m.length === 5 ? '#1,#2,#3,#4' : '#1,#2,#3')),
      '1. stacked: "All other SKUs" at the bottom of every month, under the ranks in order (it is the largest in two months)', s);
    const zero = await chart('stacked', c => ({ zero: c.scales.y.getPixelForValue(0), bases: c.getDatasetMeta(4).data.map(e => e.base) }));
    ok(zero.bases.every(v => Math.abs(v - zero.zero) < 1), '2. ... standing on the zero line', zero);
    let l = await legend('stacked');
    ok(J(l.filter(x => !x.dash).map(x => x.text)) === J(['#1', '#2', '#3', '#4', 'All other SKUs']) && l.find(x => x.text === 'All other SKUs').colour === '#c8c8c8',
      '3. ... the legend: #1-#4, then "All other SKUs" in grey', l);
    const totals = await chart('stacked', c => c.data.labels.map((_, i) => c.data.datasets.reduce((a, d) => a + d.data[i], 0)));
    ok(J(totals) === J([279, 166, 146]), '4. ... the stacks\' totals are the months\' totals', totals);
    const text = await drawn('stacked');
    ok(['OldSku1', 'SomeSKU1', 'NewSKU9', 'OldSku3'].every(n => text.includes(n)), '5. SegmentLabels: the SKU names drawn on their segments', text.slice(0, 30));
    await clickLegend('stacked', 'All other SKUs');
    const after = await chart('stacked', c => ({ hidden: !c.isDatasetVisible(4), bases: c.getDatasetMeta(0).data.map(e => e.base), zero: c.scales.y.getPixelForValue(0) }));
    ok(after.hidden && after.bases.every(v => Math.abs(v - after.zero) < 1), '6. one click on "All other SKUs" hides it; #1 then stands on zero', after);
    s = await stackOrder('grouped');
    const g = await chart('grouped', c => ({ order: c.data.datasets.map(d => d.order), x: c.data.datasets.map((d, i) => Math.round(c.getDatasetMeta(i).data[0].x)), stacked: c.options.scales.x.stacked }));
    ok(!g.stacked && g.order.every(o => o === undefined) && g.x.every((v, i) => i === 0 || v > g.x[i - 1]), '7. grouped (not stacked): side by side, "All other SKUs" the last bar of each group', g);

    // ------------------------------------------------ reference lines
    let a = await annotations('stacked');
    ok(a.length === 3 && a[0].value === 197 && a[0].display && a[1].value === 256.4 && a[1].colour === '#1F5FBFB3' && a[0].colour === '#FF0000B3' && !a[2].display,
      '8. reference lines: the mean (197, default red) and 90th percentile (256.4, its colour) of the totals; "Floor" (hidden => 1) starts off', a);
    l = await legend('stacked');
    ok(J(l.filter(x => x.dash).map(x => [x.text, x.hidden])) === J([['Monthly average', false], ['90th percentile', false], ['Floor', true]]),
      '9. ... in the legend after the datasets, as dashed lines; "Floor" struck through', l);
    ok((await drawn('stacked')).includes('197'), '10. ... the mean\'s value drawn in its tag on the axis');
    await clickLegend('stacked', 'Monthly average');
    a = await annotations('stacked'); l = await legend('stacked');
    ok(!a[0].display && a[1].display && l.find(x => x.text === 'Monthly average').hidden, '11. clicking a line in the legend switches just that line off', a);
    await clickLegend('stacked', 'Monthly average');
    ok((await annotations('stacked'))[0].display, '12. ... and clicking it again on');
    a = await annotations('linesoff');
    ok(a.length === 3 && a.every(x => !x.display), '13. Lines => 0: every line starts off', a);

    // ------------------------------------------------ a line chart on two value axes
    const t = await chart('twoaxes', c => ({
      type: c.config.type, axes: c.data.datasets.map(d => [d.label, d.yAxisID, d.borderColor]),
      right: { display: c.scales.y1.options.display, left: c.scales.y1.left > c.chartArea.right - 1, grid: c.scales.y1.options.grid.drawOnChartArea },
      titles: [c.scales.y.options.title.text, c.scales.y1.options.title.text],
      ticks: { y: c.scales.y.getLabelItems().map(i => String(i.label)), y1: c.scales.y1.getLabelItems().map(i => String(i.label)) },
      tip: c.options.plugins.tooltip.callbacks.label({ dataset: c.data.datasets[1], dataIndex: 2, parsed: { y: c.data.datasets[1].data[2] }, label: c.data.labels[2] }),
      lines: Object.values(c.options.plugins.annotation.annotations).map(a => [a.scaleID, Math.round(a.value * 1000) / 1000]) }));
    ok(t.type === 'line' && J(t.axes) === J([['Shipments', 'y', '#1F78B4'], ['Error rate', 'y1', '#E6550D']]), '14. line chart: Shipments on the left axis, Error rate on the right, in their colours', t.axes);
    ok(t.right.left && t.right.grid === false && J(t.titles) === J(['Shipments', 'Error rate']), '15. ... the right axis right of the plot, without gridlines of its own; both titled', t);
    ok(t.ticks.y.some(x => /^\d{1,2},\d{3}$/.test(x)) && t.ticks.y1.every(x => /%$/.test(x)), '16. ... each axis\'s number format (14,000; 0.4%)', t.ticks);
    ok(t.tip === 'Error rate: 1.17%', '17. ... the tooltip in its axis\'s format', t.tip);
    ok(J(t.lines) === J([['y1', 0.66], ['y1', 1]]), '18. ... its lines on the right axis: a statistic of "Error rate" by itself, the target by axis => right', t.lines);
    await clickLegend('twoaxes', 'Error rate');
    const hiddenRight = await chart('twoaxes', c => ({ right: c.scales.y1.options.display, lines: Object.values(c.options.plugins.annotation.annotations).map(a => a.display !== false) }));
    ok(hiddenRight.lines.every(x => !x), '19. hiding Error rate takes its lines (on its axis) away', hiddenRight);

    // ------------------------------------------------ one dataset
    const one = await chart('single', c => ({ bg: c.data.datasets[0].backgroundColor, legend: c.legend.legendItems.map(x => x.text) }));
    ok(Array.isArray(one.bg) && new Set(one.bg.slice(0, 4)).size === 4 && J(one.legend) === J(['Ten thousand']), '20. one dataset: a colour per bar; the legend lists only the line', one);

    // ------------------------------------------------ the legend's position
    for (const [id, pos] of [['legend-top', 'top'], ['legend-left', 'left'], ['legend-right', 'right'], ['stacked', 'bottom']]) {
      const p = await chart(id, c => ({ position: c.options.plugins.legend.position, legend: { top: c.legend.top, bottom: c.legend.bottom, left: c.legend.left, right: c.legend.right }, area: c.chartArea }));
      const where = { top: p.legend.bottom <= p.area.top, bottom: p.legend.top >= p.area.bottom, left: p.legend.right <= p.area.left, right: p.legend.left >= p.area.right }[pos];
      ok(p.position === pos && where, `21. Legend => '${pos}': the legend ${pos === 'top' || pos === 'bottom' ? (pos === 'top' ? 'above' : 'below') : 'to the ' + pos + ' of'} the plot`, p);
    }

    // ------------------------------------------------ the canvas titles and their checkbox
    const titled = () => chart('titled', c => ({ title: c.options.plugins.title.display ? c.options.plugins.title.text : null,
      sub: c.options.plugins.subtitle.display ? c.options.plugins.subtitle.text : null, plot: Math.round(c.chartArea.bottom - c.chartArea.top), height: c.height }));
    let ti = await titled();
    ok(ti.title === 'Returns: top SKUs' && ti.sub === '2025-12-01 to 2026-02-28', '22. CanvasTitle: the title and the period drawn on the chart', ti);
    await page.click('#titled-titles'); await page.waitForTimeout(1000);
    const off = await titled();
    ok(off.title === null && off.sub === null && Math.abs(off.plot - ti.plot) <= 2 && off.height < ti.height,
      '23. unticking "Show Titles": both gone, the canvas shorter by their height, the plot the same size', [ti, off]);
    await page.click('#titled-titles'); await page.waitForTimeout(1000);
    const on = await titled();
    ok(on.title === ti.title && Math.abs(on.height - ti.height) <= 2, '24. ... ticking it again brings them back', on);

    if (process.env.SHOT) await page.screenshot({ path: process.env.SHOT, fullPage: true });
    ok(errors.length === 0, '25. no JavaScript errors', errors);
  } finally {
    await b.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
  console.log(`\n${fails ? fails + ' failed' : 'all passed'}`);
  process.exit(fails ? 1 : 0);
})().catch(e => { console.log('CRASH', e.message.split('\n')[0]); process.exit(1); });
