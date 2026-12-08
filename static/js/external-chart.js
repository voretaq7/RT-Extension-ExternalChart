/*
 * RT::Extension::ExternalChart -- the dashboard box's chart.
 *
 * /Elements/ExternalChartBox renders the box's HTML and calls
 *
 *   ExternalChart.init({ id, chart, type, stacked, height, refresh,
 *                        segmentLabels, linesOff, numberFormat, scheme, data, messages,
 *                        titles, legend })
 *
 * which draws the chart from data (the Helper's result, computed while the
 * page was built; its reference lines with chartjs-plugin-annotation) and
 * refetches /Helpers/ExternalChartData when a date or filter changes, the
 * Refresh button is pressed, or every `refresh` seconds. The request sends
 * every field of the box's form: Start, End and the filters (dropdowns, or
 * hidden fields for fixed choices). Datasets and lines with axis 'right'
 * are drawn against a second value axis on the right (y1). A dataset's
 * "descriptions" (the chart's description column) go in the tooltip under
 * each segment's or point's value. The TSV button gets the same query, with
 * Format=tsv, when it's clicked.
 *
 * titles (with the downloads): { text, start, end } -- the chart's title
 * and the period (as a subtitle, kept up to date on each redraw), drawn
 * on the PNG with "Show Headers", never on the box (its own heading is the
 * title). The image grows by the room they take, so the plot keeps its
 * size.
 *
 * legend: the legend's position, top | bottom | left | right (default
 * bottom).
 *
 * The PNG button (`<id>-png`, in the box's options under the chart) saves
 * the chart as an image: as drawn on the screen (the legend, the reference
 * lines, the datasets shown), with the titles if "Show Headers"
 * (`<id>-headers`) is checked, 1200 pixels wide and as tall as that makes
 * it (a pie's cut to the pie, its legend and the titles, centred), on a
 * background in the Light or Dark choice beside it (`<id>-mode`, starting
 * on the page's own). See exportPNG.
 */
(function () {
    'use strict';

    // The segment's own name (the Helper's rank layout), else ''.
    function segmentName(ds, i) { return ds.names && ds.names[i] ? ds.names[i] : ''; }

    // A segment's or point's description (the chart's "description"
    // column) as tooltip lines: one per line of the text, long lines
    // wrapped at word breaks to about `width` characters (a word longer
    // than that stays whole). [] if none.
    function descriptionLines(ds, i, width) {
        var text = ds.descriptions && ds.descriptions[i];
        if (!text) return [];
        width = width || 60;
        var out = [];
        String(text).split(/\r\n|\r|\n/).forEach(function (para) {
            var line = '';
            para.split(/\s+/).forEach(function (word) {
                if (!word) return;
                if (line && line.length + 1 + word.length > width) { out.push(line); line = word; }
                else line = line ? line + ' ' + word : word;
            });
            if (line) out.push(line);
        });
        return out;
    }

    // A colour as [r, g, b, opacity 0..1]: #RRGGBB, #RRGGBBAA, rgb(), rgba().
    function parseColour(c) {
        var m = /^#([0-9a-f]{6})([0-9a-f]{2})?$/i.exec(c || '');
        if (m) return [0, 2, 4].map(function (k) { return parseInt(m[1].substr(k, 2), 16); })
                     .concat(m[2] ? parseInt(m[2], 16) / 255 : 1);
        if ((m = /rgba?\(([^)]+)\)/.exec(c || ''))) {
            var v = m[1].split(',').map(parseFloat);
            return [v[0], v[1], v[2], v.length > 3 ? v[3] : 1];
        }
        return null;
    }

    // Dark text on light colours, white on dark ones. A partly transparent
    // colour is judged as it looks over `under` ([r, g, b]; default white):
    // its opacity's share of the colour plus the rest of what's beneath.
    // Light or dark: perceived brightness 0.299 R + 0.587 G + 0.114 B over
    // 150 (of 255).
    function textColour(bg, under) {
        var c = parseColour(bg);
        if (!c) return '#222';
        under = under || [255, 255, 255];
        var rgb = [0, 1, 2].map(function (k) { return c[k] * c[3] + under[k] * (1 - c[3]); });
        return 0.299 * rgb[0] + 0.587 * rgb[1] + 0.114 * rgb[2] > 150 ? '#222' : '#fff';
    }

    // The colour behind an element: the first ancestor with a (non-
    // transparent) background, e.g. the dashboard's card; white if none.
    function backgroundOf(el) {
        for (; el && el.nodeType === 1; el = el.parentElement) {
            var c = parseColour(getComputedStyle(el).backgroundColor);
            if (c && c[3] > 0) return c.slice(0, 3);
        }
        return [255, 255, 255];
    }

    // Light or dark, as text colour judges it: [r, g, b] darker than 150.
    function isDark(rgb) { return 0.299 * rgb[0] + 0.587 * rgb[1] + 0.114 * rgb[2] <= 150; }

    // The PNG's width, in pixels; its height keeps the chart's proportions.
    var EXPORT_WIDTH = 1200;

    // How an image in the other mode than the page's is drawn: its
    // background, and Chart.js's text, gridline and axis border colours
    // (as the example dark theme sets them) and the gap between wedges.
    // In the page's own mode the image is as the screen shows it.
    var LOOKS = {
        light: { background: [255, 255, 255], color: '#666', grid: 'rgba(0, 0, 0, 0.1)', border: 'rgba(0, 0, 0, 0.1)', arc: '#fff' },
        dark:  { background: [33, 37, 41], color: '#B2B6BA', grid: 'rgba(255, 255, 255, 0.15)', border: 'rgba(255, 255, 255, 0.25)', arc: '#212529' }
    };

    // A file name as the TSV download's (RT::Extension::ExternalChart's
    // TSV): CHART_CHOICES_START_END, the filter choices in filter-name
    // order, anything but letters, digits, _ . and - as -.
    function fileName(chart, shown) {
        var filters = shown.filters || {};
        var parts = [chart].concat(Object.keys(filters).sort().map(function (k) { return filters[k]; }), [shown.start, shown.end]);
        return parts.filter(function (p) { return p !== undefined && p !== null; })
                    .join('_').replace(/[^A-Za-z0-9_.-]+/g, '-');
    }

    // Reference line tags: each displayed line's value in an arrow-shaped
    // tag on the value axis, pointing at the line, in the line's colour and
    // opacity. The tag reads the line's annotation (chartjs-plugin-
    // annotation draws the line; its own label is off, its content is the
    // tag's text). Scale numbers a tag would cover are left out (tickColour
    // below), and the axis is widened to fit the widest tag (fitTags).
    var TAG = { height: 18, tip: 7, pad: 5, font: function () { return 'bold 11px ' + Chart.defaults.font.family; } };

    function shownLines(chart) {
        var a = chart.options.plugins.annotation;
        return a ? Object.values(a.annotations || {}).filter(function (l) { return l.display !== false; }) : [];
    }

    function tagWidth(ctx, text) {
        ctx.save();
        ctx.font = TAG.font();
        var w = ctx.measureText(text).width;
        ctx.restore();
        return w + 2 * TAG.pad + TAG.tip;
    }

    // A value axis's lines: those drawn against it (y left, y1 right).
    function linesOf(scale) {
        return shownLines(scale.chart).filter(function (l) { return l.scaleID === scale.id; });
    }

    // The room an axis title takes, across the axis.
    function titleSpace(scale) {
        var t = scale.options.title;
        if (!t || !t.display) return 0;
        var h = Chart.helpers;
        return h && h.toFont && h.toPadding ? h.toFont(t.font).lineHeight + h.toPadding(t.padding).height : 20;
    }

    // y axis: at least as wide as the widest tag on it, plus its title.
    function fitTags(scale) {
        var widest = 0;
        linesOf(scale).forEach(function (l) { widest = Math.max(widest, tagWidth(scale.ctx, l.label.content)); });
        var need = widest ? widest + 2 + titleSpace(scale) : 0;
        if (need && scale.width < need) scale.width = need;
    }

    // Two value axes share gridlines: the right axis (y1) gets as many
    // steps as the left (y), so each of its numbers sits on a left
    // gridline. Normally the left axis's ticks are Chart.js's own and the
    // right axis follows: the smallest "nice" step (NICE x a power of
    // ten) that takes that many steps from 0 (or below its lowest value)
    // past its highest. An axis with a fixed Max (and Min, default 0)
    // leads instead: its range in nice steps, as many as possible close to
    // the left's own count, and the other axis follows that. Both fixed:
    // the left's division, the right's range in the same number of equal
    // steps. Only while both axes have a dataset shown.
    //
    // Chart.js fits the left axis before the right in each layout pass,
    // and calls an axis's afterDataLimits (after chartjs-plugin-
    // annotation has stretched it for the lines) before afterBuildTicks.
    var NICE = [1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10];
    function clean(v) { return parseFloat(v.toPrecision(12)); }
    function niceAtLeast(x) {
        if (!(x > 0)) return 1;
        var e = Math.pow(10, Math.floor(Math.log10(x)));
        for (var i = 0; i < NICE.length; i++) if (NICE[i] * e >= x * (1 - 1e-9)) return clean(NICE[i] * e);
        return clean(10 * e);
    }
    // The smallest nice step whose `k` steps, from a multiple of it at or
    // below lo, reach hi.
    function fitSteps(lo, hi, k) {
        var step = niceAtLeast((hi - lo) / k);
        for (var n = 0; n < 60; n++) {
            var min = clean(Math.floor(clean(lo / step)) * step);
            if (clean(min + step * k) >= hi) return { min: min, step: step };
            step = niceAtLeast(step * 1.000001);
        }
        return { min: lo, step: (hi - lo) / k };
    }
    // A fixed range in nice steps: the count of steps (2 to 10) nearest
    // `natural`, fewer on a tie.
    function divide(lo, hi, natural) {
        var best = null, range = hi - lo;
        for (var e = Math.floor(Math.log10(range)) - 2; e <= Math.floor(Math.log10(range)); e++) {
            NICE.forEach(function (m) {
                var step = clean(m * Math.pow(10, e)), k = range / step;
                if (Math.abs(k - Math.round(k)) > 1e-9 || Math.round(k) < 2 || Math.round(k) > 10) return;
                k = Math.round(k);
                if (!best || Math.abs(k - natural) < Math.abs(best.k - natural) ||
                    (Math.abs(k - natural) === Math.abs(best.k - natural) && k < best.k)) best = { k: k, step: step };
            });
        }
        return best ? { min: lo, step: best.step, k: best.k } : null;
    }
    function fixedRange(scale) {
        var o = scale.options;
        if (typeof o.max !== 'number') return null;
        var lo = typeof o.min === 'number' ? o.min : 0;
        return o.max > lo ? { lo: lo, hi: o.max } : null;
    }
    function setTicks(scale, min, step, k) {
        var ticks = [];
        for (var i = 0; i <= k; i++) ticks.push({ value: clean(min + i * step) });
        scale.ticks = ticks;
        scale.min = scale.start = ticks[0].value;
        scale.max = scale.end = ticks[k].value;
        scale.$steps = k;
    }
    function dataLimits(scale) { scale.$lo = scale.min; scale.$hi = scale.max; }
    function aligned(chart) {
        var shown = function (id) { return chart.data.datasets.some(function (ds, i) { return ds.yAxisID === id && chart.isDatasetVisible(i); }); };
        return chart.scales.y && chart.scales.y1 && shown('y') && shown('y1');
    }
    function alignTicks(scale) {
        var chart = scale.chart, y = chart.scales.y, y1 = chart.scales.y1;
        if (scale.id === 'y') scale.$natural = Math.max(1, scale.ticks.length - 1);
        scale.$steps = Math.max(1, scale.ticks.length - 1);
        if (!aligned(chart)) return;
        var leftFixed = fixedRange(y), rightFixed = fixedRange(y1), d;
        var natural = y.$natural;
        if (leftFixed) {
            // The left divides its own range; the right follows (or, fixed
            // too, takes the same number of equal steps).
            d = divide(leftFixed.lo, leftFixed.hi, natural);
            if (!d) return;
            if (scale.id === 'y') return setTicks(y, d.min, d.step, d.k);
            if (rightFixed) return setTicks(y1, rightFixed.lo, (rightFixed.hi - rightFixed.lo) / d.k, d.k);
            var f = fitSteps(y1.$lo, y1.$hi, d.k);
            return setTicks(y1, f.min, f.step, d.k);
        }
        if (rightFixed) {
            // The right leads: its range in nice steps; the left fits them.
            d = divide(rightFixed.lo, rightFixed.hi, natural);
            if (!d) return;
            if (scale.id === 'y1') return setTicks(y1, d.min, d.step, d.k);
            var g = fitSteps(y.$lo, y.$hi, d.k);
            return setTicks(y, g.min, g.step, d.k);
        }
        // Neither fixed: the left's own ticks; the right fits as many steps.
        if (scale.id === 'y1') {
            var h = fitSteps(y1.$lo, y1.$hi, y.$steps);
            setTicks(y1, h.min, h.step, y.$steps);
        }
    }

    // y axis numbers: transparent where a tag covers them.
    function tickColour(c) {
        var s = c.scale, y = s.getPixelForValue(c.tick.value);
        var covered = linesOf(s).some(function (l) {
            return Math.abs(y - s.getPixelForValue(l.value)) < TAG.height / 2 + 6;
        });
        return covered ? 'rgba(0,0,0,0)' : Chart.defaults.color;
    }

    var lineTags = {
        id: 'externalChartLineTags',
        afterDatasetsDraw: function (chart) {
            var ctx = chart.ctx, area = chart.chartArea;
            var under = (chart.$externalChart || {}).background;
            var drawn = [];
            ctx.save();
            ctx.font = TAG.font();
            ctx.textAlign = 'left';
            ctx.textBaseline = 'middle';
            // On the left axis the tag points right, its tip at the plot's
            // left edge; on the right axis it points left from the right
            // edge.
            shownLines(chart).forEach(function (l) {
                var scale = chart.scales[l.scaleID];
                if (!scale) return;
                var onRight = l.scaleID === 'y1';
                var y = scale.getPixelForValue(l.value), text = l.label.content;
                var w = tagWidth(ctx, text), h = TAG.height / 2;
                var tip = onRight ? area.right : area.left, dir = onRight ? 1 : -1;
                var left = onRight ? tip : tip - w, right = onRight ? tip + w : tip;
                ctx.beginPath();
                ctx.moveTo(tip, y);
                ctx.lineTo(tip + dir * TAG.tip, y - h);
                ctx.lineTo(tip + dir * w, y - h);
                ctx.lineTo(tip + dir * w, y + h);
                ctx.lineTo(tip + dir * TAG.tip, y + h);
                ctx.closePath();
                ctx.fillStyle = l.borderColor;
                ctx.fill();
                var text_colour = textColour(l.borderColor, under);
                ctx.fillStyle = text_colour;
                ctx.fillText(text, (onRight ? left + TAG.tip : left) + TAG.pad, y + 0.5);
                drawn.push({ text: text, value: l.value, axis: onRight ? 'right' : 'left', left: left, right: right, y: y,
                             fill: l.borderColor, textColour: text_colour });
            });
            ctx.restore();
            chart.$externalChartTags = drawn;    // what was drawn, for tests and debugging
        }
    };

    // Pie and doughnut with the legend at the side: Chart.js centres the
    // pie in all the room the legend leaves, so a wide box puts space
    // between them. After the layout, the plot area is made the pie's own
    // size, the legend put beside it (as far from it as Chart.js had the
    // legend from the plot), and what's drawn -- the pie and the legend's
    // entries, not the padding around them in the legend's box -- centred
    // in the box, where Chart.js centres the titles too. The legend's click
    // areas follow (Chart.js works them out after the layout).
    var compactPie = {
        id: 'externalChartCompactPie',
        afterLayout: function (chart) {
            var legend = chart.legend, a = chart.chartArea;
            if (!legend || !legend.options || !legend.options.display || !a) return;
            var pos = legend.options.position;
            if (pos !== 'left' && pos !== 'right') return;
            var w = a.right - a.left, d = Math.min(w, a.bottom - a.top);
            if (w - d < 1) return;
            var lw = legend.right - legend.left;
            var pad = Math.min(lw / 2, (legend.options.labels && legend.options.labels.padding) || 0);
            var gap = Math.max(0, pos === 'right' ? legend.left - a.right : a.left - legend.right);
            var from = Math.min(a.left, legend.left), to = Math.max(a.right, legend.right);
            var drawn = d + gap + lw - pad;                 // the pie's left to the entries' right, or the reverse
            var x = (from + to) / 2 - drawn / 2;
            if (pos === 'right') { a.left = x; a.right = x + d; legend.left = a.right + gap; }
            else { legend.left = x - pad; a.left = legend.left + lw + gap; a.right = a.left + d; }
            legend.right = legend.left + lw;
            a.width = d;
        }
    };

    // SegmentLabels: draw each bar segment's name inside it when it fits.
    // Drawn on the canvas, so it is in emailed dashboards too.
    //
    // Drawn last, over the reference lines: chartjs-plugin-annotation draws
    // them in its own afterDatasetsDraw, and Chart.js calls registered
    // plugins (annotation) before a chart's own (this one). Each name gets
    // an outline in its segment's colour, so a line crossing it stops
    // short of the letters.
    var segmentLabels = {
        id: 'externalChartSegmentLabels',
        afterDatasetsDraw: function (chart) {
            var ctx = chart.ctx;
            ctx.save();
            ctx.font = '11px ' + Chart.defaults.font.family;
            ctx.textAlign = 'center';
            ctx.textBaseline = 'middle';
            ctx.lineJoin = 'round';
            ctx.lineWidth = 3;
            chart.data.datasets.forEach(function (ds, d) {
                var meta = chart.getDatasetMeta(d);
                if (meta.hidden) return;
                meta.data.forEach(function (bar, i) {
                    var text = segmentName(ds, i);
                    if (!text) return;
                    var p = bar.getProps(['x', 'y', 'base', 'width'], true);
                    var h = Math.abs(p.base - p.y);
                    if (h < 14 || ctx.measureText(text).width > p.width - 4) return;
                    var bg = bar.options && bar.options.backgroundColor;
                    bg = typeof bg === 'string' ? bg : '';
                    if (bg) {
                        ctx.strokeStyle = bg;
                        ctx.strokeText(text, p.x, (p.y + p.base) / 2);
                    }
                    ctx.fillStyle = textColour(bg);
                    ctx.fillText(text, p.x, (p.y + p.base) / 2);
                });
            });
            ctx.restore();
        }
    };

    function value(ctx) { return ctx.parsed !== null && typeof ctx.parsed === 'object' ? ctx.parsed.y : ctx.parsed; }

    // A pie or doughnut draws each dataset as a ring (the first outermost)
    // and each label as a wedge of every ring. Values data (layout
    // "values": a dataset per column) is that already: a ring per column, a
    // wedge per label, its "other" label (other_index) a grey wedge (see
    // apply). Rank and series data are laid out for bars (a dataset per
    // rank or series value, the labels along the x axis), so as a pie they
    // are turned round: a ring per label (a single period: one ring), a
    // wedge per rank or series value, in the same place and colour in every
    // ring.
    //   With one label the wedges are named after their series values (the
    //   SKUs), and ranks the period doesn't have are left out; with
    //   several, after the ranks (#1, #2, ...) or series values, each
    //   ring's own SKU in its tooltip, under the ring's label.
    // The "other" dataset is a grey wedge named after other_label (marked
    // in otherWedges). The server says which layout the data has (usable()).
    // Chart data says how its datasets are laid out (rank, series or
    // values); data without that is an error. A server error has no data
    // (nothing to draw) and its own message.
    var LAYOUTS = { rank: true, series: true, values: true };
    function usable(data) {
        return LAYOUTS.hasOwnProperty(data.layout) ||
               !(data.labels || []).length && !(data.datasets || []).length && !(data.lines || []).length;
    }

    function pieData(data) {
        var sets = data.datasets || [], labels = data.labels || [];
        var layout = data.layout;
        if (layout === 'values' || !sets.length || !labels.length) return data;
        function seriesOf(ds, i) { return layout === 'rank' ? segmentName(ds, i) : ds.label; }
        function ring(label, wedges) {
            return { label: label,
                     data:  wedges.map(function (w) { return w.value; }),
                     names: wedges.map(function (w) { return w.name || ''; }),
                     descriptions: wedges.map(function (w) { return w.description || null; }),
                     otherWedges:  wedges.map(function (w) { return w.other; }) };
        }
        var out = {};
        Object.keys(data).forEach(function (k) { out[k] = data[k]; });

        var one = labels.length === 1;
        var wedgeSets = one ? sets.filter(function (ds) { return ds.data[0]; }) : sets;
        out.labels = wedgeSets.map(function (ds) { return one && !ds.other ? seriesOf(ds, 0) || ds.label : ds.label; });
        out.datasets = labels.map(function (label, r) {
            return ring(label, wedgeSets.map(function (ds) {
                return { value: ds.data[r] || 0, name: one && !ds.other ? '' : segmentName(ds, r),
                         description: ds.descriptions ? ds.descriptions[r] : null, other: !!ds.other };
            }));
        });
        return out;
    }

    function init(cfg) {
        var box    = document.getElementById(cfg.id);
        var canvas = document.getElementById(cfg.id + '-canvas');
        var form   = document.getElementById(cfg.id + '-form');
        var errBox = document.getElementById(cfg.id + '-error');
        var warnBox = document.getElementById(cfg.id + '-warning');
        var warnText = warnBox && warnBox.querySelector('.external-chart-warning-text');
        var warnClose = warnBox && warnBox.querySelector('.external-chart-warning-close');
        // Closed: not shown again until the page is loaded again.
        var warningsClosed = false;
        if (warnClose) warnClose.addEventListener('click', function () {
            warningsClosed = true;
            warnBox.hidden = true;
        });
        var headersBox = document.getElementById(cfg.id + '-headers');
        if (!box || !canvas || typeof Chart === 'undefined') return;

        // The titles (the PNG's "Show Headers"): the chart's title and the
        // period. The container's own height (the box's Height) is the
        // plot's; the titles' height is added to it while they're drawn.
        var titles     = cfg.titles || null;
        var container  = canvas.parentNode;
        var baseHeight = parseFloat(container.style.height) || container.offsetHeight;
        var period     = titles ? { start: titles.start, end: titles.end } : {};
        function periodText() {
            return period.start && period.end ? cfg.messages.period.replace('%START%', period.start).replace('%END%', period.end) : '';
        }

        var type  = cfg.type;
        var round = type === 'pie' || type === 'doughnut';
        var fmt   = new Intl.NumberFormat(undefined, cfg.numberFormat || {});
        // The value axes (the box's Axes): y on the left, y1 on the right,
        // each with its own number format.
        var axes  = cfg.axes || {};
        var left  = axes.left || {}, rightAxis = axes.right || {};
        var fmts  = { y:  left.numberFormat      ? new Intl.NumberFormat(undefined, left.numberFormat)      : fmt,
                      y1: rightAxis.numberFormat ? new Intl.NumberFormat(undefined, rightAxis.numberFormat) : fmt };
        function axisOf(o) { return o && o.axis === 'right' ? 'y1' : 'y'; }
        // Whether a value axis has anything shown: the left always; the
        // right while one of its datasets is shown (it's drawn with
        // display 'auto', so it goes when they're all hidden).
        function axisShown(c, id) {
            return id === 'y' || c.data.datasets.some(function (ds, i) { return ds.yAxisID === id && c.isDatasetVisible(i); });
        }

        // RT's colour scheme ($JSChartColorScheme). Like RT's own charts, a
        // single dataset gets one colour per bar/slice set explicitly, and
        // the colorschemes plugin colours several datasets.
        var scheme  = cfg.scheme;
        var parts   = scheme.split('.');
        var palette = (Chart.colorschemes && Chart.colorschemes[parts[0]] && Chart.colorschemes[parts[0]][parts[1]]) || [];

        // Reference lines: the current ones (the Helper's "lines"), and
        // which the user has switched on or off in the legend, by label.
        // Kept through redraws (a date or filter change), not page loads.
        // A line not yet clicked: off if Lines => 0 or the line's
        // "hidden" setting.
        var lines = [], lineOff = {};
        var withLines = !round && !!Chart.registry.plugins.get('annotation');
        function isOff(line) {
            return Object.prototype.hasOwnProperty.call(lineOff, line.label) ? lineOff[line.label] : !!(cfg.linesOff || line.hidden);
        }

        // The period and filter choices the chart shows (the data's), for the
        // image's file name.
        var shown = {};
        function apply(chart, data) {
            if (data.start || data.end) shown = { start: data.start, end: data.end, filters: data.filters };
            if (round) data = pieData(data);
            var single = data.datasets.length === 1;
            lines = withLines ? (data.lines || []) : [];
            // With an "other" dataset, or a dataset with its own colour (a
            // values column's "color"), colour every dataset here: its own
            // colour, else grey for "other", else the scheme's colours in
            // order. Not by the colour scheme plugin, which would recolour
            // them all.
            var own = data.datasets.some(function (ds) { return ds.color; }) ||
                      (!single && data.datasets.some(function (ds) { return ds.other; }));
            // A pie's rings from rank or series data (pieData): each wedge
            // the scheme's colours in order, the same in every ring, the
            // "other" ones grey.
            var wedges = data.datasets.some(function (ds) { return ds.otherWedges; });
            // Values data's "other" label: grey where each label has its own
            // colour (a pie's wedges, a single dataset's bars), the other
            // labels the scheme's colours in order.
            var otherAt = data.layout === 'values' && typeof data.other_index === 'number' ? data.other_index : -1;
            var byLabel = function () {
                var k = 0;
                return data.labels.map(function (l, i) { return i === otherAt ? '#c8c8c8' : palette[k++ % (palette.length || 1)]; });
            };
            if (otherAt >= 0 && round) wedges = true;
            var n = 0;
            data.datasets.forEach(function (ds) {
                if (ds.otherWedges) {
                    var k = 0;
                    ds.backgroundColor = ds.otherWedges.map(function (o) { return o ? '#c8c8c8' : palette[k++ % (palette.length || 1)]; });
                    return;
                }
                if (otherAt >= 0 && round && !ds.color) { ds.backgroundColor = byLabel(); return; }
                if (!round) ds.yAxisID = axisOf(ds);
                // A stacked chart's "other" dataset at the bottom of every
                // stack, under the ranks, whatever its size (Chart.js stacks
                // by "order", lowest first; the legend keeps its own order).
                if (!round && cfg.stacked && ds.other) ds.order = -1;
                if (own) {
                    ds.backgroundColor = ds.borderColor = ds.color || (ds.other ? '#c8c8c8' : palette[n++ % (palette.length || 1)]);
                    return;
                }
                if (single && type !== 'line') ds.backgroundColor = otherAt >= 0 ? byLabel() : palette;
                if (single && type === 'line') { ds.borderColor = palette[1]; ds.backgroundColor = palette[1]; }
            });
            canvas.parentNode.hidden = !data.labels.length;   // no data (e.g. an error): no empty axes
            chart.data.labels   = data.labels;
            chart.data.datasets = data.datasets;
            chart.options.plugins.colorschemes.scheme = single || own || wedges ? '' : scheme;
            chart.options.plugins.legend.display      = round || !single || lines.length > 0;
            if (!round) chart.options.scales.y1.display = data.datasets.some(function (ds) { return ds.yAxisID === 'y1'; }) ? 'auto' : false;
            chart.options.plugins.annotation.annotations = lineAnnotations(chart);
            if (titles) {
                if (data.start && data.end) period = { start: data.start, end: data.end };
                chart.options.plugins.subtitle.text = periodText();
            }
        }

        // Draw the titles or not (only ever for the PNG), keeping the plot
        // the size it has without them: lay the chart out at the box's Height without and
        // with them, and grow the container by the difference. Measured,
        // not computed from the fonts: the room the titles take depends on
        // the rest of the layout (with nothing else above the plot, Chart.js
        // keeps room for the top axis label, which the titles then use).
        // Done again after each reload, as new data can change the axes.
        // All in one task, so only the result is painted.
        var titlesOn = false;
        function plotHeight() { return chart.chartArea.bottom - chart.chartArea.top; }
        function fitTitles() {
            var p = chart.options.plugins, show = titlesOn;
            container.style.height = baseHeight + 'px';
            chart.resize();
            p.title.display = p.subtitle.display = false;
            chart.update('none');
            if (show) {
                var without = plotHeight();
                p.title.display    = !!titles.text;
                p.subtitle.display = !!periodText();
                chart.update('none');
                var extra = Math.ceil(without - plotHeight());    // whole pixels, as the canvas has
                if (extra > 0) {
                    container.style.height = (baseHeight + extra) + 'px';
                    chart.resize();
                }
            }
        }

        // Reference lines: a dashed line across the value axis per line,
        // in its colour (#RRGGBBAA, so partly transparent by default), with
        // its value in an arrow tag on the axis (lineTags); its name is in
        // the legend. Drawn by chartjs-plugin-annotation, which also
        // stretches the axis to include a line -- only a displayed one, so
        // switching a line off lets the axis shrink back to the bars.
        //
        // A line is drawn against its axis (y, or y1 on the right). One on
        // the right axis is off while that axis has nothing shown. (Worked
        // out here, not as a scriptable display, which the plugin would
        // count as on when fitting the axis.)
        function lineAnnotations(c) {
            var out = {};
            lines.forEach(function (line, i) {
                var id = axisOf(line);
                out['line' + i] = {
                    type: 'line',
                    display: !isOff(line) && axisShown(c, id),
                    scaleID: id,
                    value: line.value,
                    borderColor: line.color,
                    borderWidth: 2,
                    borderDash: [6, 4],
                    drawTime: 'afterDatasetsDraw',
                    label: { display: false, content: fmts[id].format(line.value) }   // drawn as a tag
                };
            });
            return out;
        }

        // Legend: the datasets as boxes (as before), then a dashed line per
        // reference line, in its colour, with its label; struck through
        // when switched off. Clicking a line's entry switches it; clicking
        // a dataset's hides it as usual. (Not for pie/doughnut, whose
        // legend lists the slices.)
        var legendDefaults = Chart.defaults.plugins.legend;
        var legendPosition = /^(?:top|bottom|left|right)$/.test(cfg.legend) ? cfg.legend : 'bottom';
        var legendLabels = round ? {} : {
            usePointStyle: true,
            pointStyleWidth: 40,      // a 40px box or line, like the default legend box
            generateLabels: function (c) {
                // In dataset order (#1, #2, ..., the "other" last), not
                // the stacking order, which puts "other" first.
                var items = legendDefaults.labels.generateLabels(c).sort(function (a, b) { return a.datasetIndex - b.datasetIndex; });
                // One dataset coloured bar by bar: no entry for it (there
                // was no legend at all before lines), only the lines.
                if (c.data.datasets.length === 1 && type !== 'line') items = [];
                var fontColor = items.length ? items[0].fontColor : Chart.defaults.color;
                items.forEach(function (item) { item.pointStyle = 'rect'; });
                lines.forEach(function (line, i) {
                    items.push({
                        text: line.label,
                        lineIndex: i,
                        pointStyle: 'line',
                        fillStyle: 'transparent',
                        strokeStyle: line.color,
                        lineWidth: 2,
                        lineDash: [6, 4],
                        hidden: isOff(line) || !axisShown(c, axisOf(line)),
                        fontColor: fontColor
                    });
                });
                return items;
            }
        };
        function legendClick(e, item, legend) {
            if (item.lineIndex === undefined) {
                legendDefaults.onClick.call(this, e, item, legend);
                // Hiding a dataset can empty the right axis, taking its
                // lines with it (and showing one brings them back).
                chart.options.plugins.annotation.annotations = lineAnnotations(chart);
                chart.update();
                return;
            }
            var line = lines[item.lineIndex];
            if (!line) return;
            lineOff[line.label] = !isOff(line);
            chart.options.plugins.annotation.annotations = lineAnnotations(chart);
            chart.update();
        }

        function valueAxis(a, position, f) {
            var o = {
                position: position,
                stacked: !!cfg.stacked,
                beginAtZero: a.beginAtZero !== false,
                afterFit: fitTags,
                afterDataLimits: dataLimits,
                afterBuildTicks: alignTicks,
                title: { display: !!a.title, text: a.title || '' },
                ticks: { color: tickColour, callback: function (v) { return f.format(v); } }
            };
            if (typeof a.min === 'number') o.min = a.min;
            if (typeof a.max === 'number') o.max = a.max;
            return o;
        }

        var chart = new Chart(canvas, {
            type: type,
            plugins: (cfg.segmentLabels && type === 'bar' ? [segmentLabels] : []).concat(withLines ? [lineTags] : [], round ? [compactPie] : []),
            data: { labels: [], datasets: [] },
            options: {
                maintainAspectRatio: false,
                plugins: {
                    colorschemes: { scheme: scheme },
                    legend: round ? { display: true, position: legendPosition }
                                  : { display: true, position: legendPosition, labels: legendLabels, onClick: legendClick },
                    annotation: { annotations: {} },
                    title:    { display: false, text: titles ? titles.text || '' : '' },
                    subtitle: { display: false, text: '' },
                    tooltip: { callbacks: Object.assign(round ? {
                        // Several rings: which one (its label, e.g. the month).
                        title: function (items) { return items.length && items[0].chart.data.datasets.length > 1 ? items[0].dataset.label : ''; }
                    } : {}, { label: function (ctx) {
                        var name = segmentName(ctx.dataset, ctx.dataIndex) || (round ? ctx.label : ctx.dataset.label);
                        return (name ? name + ': ' : '') + (round ? fmt : fmts[ctx.dataset.yAxisID] || fmt).format(value(ctx));
                    }, afterLabel: function (ctx) {
                        return descriptionLines(ctx.dataset, ctx.dataIndex);
                    } }) }
                },
                scales: round ? {} : {
                    x: { stacked: !!cfg.stacked, grid: { display: false } },
                    y:  valueAxis(left, 'left', fmts.y),
                    // Gridlines only from the left axis: one set across the chart.
                    y1: Object.assign(valueAxis(rightAxis, 'right', fmts.y1), { display: false, grid: { drawOnChartArea: false } })
                }
            }
        });
        chart.$externalChart = { background: backgroundOf(canvas) };   // what the tags' text is judged against
        var firstData = cfg.data;
        if (!usable(firstData)) {
            showError(cfg.messages.unreadable);
            firstData = { labels: [], datasets: [], lines: [] };
        }
        apply(chart, firstData);
        chart.update('none');

        // The data's warnings (e.g. a definition the server reads another
        // way), one per line, unless closed.
        function showWarnings(list) {
            if (!warnBox || !warnText) return;
            warnText.textContent = (list || []).join('\n');
            warnBox.hidden = warningsClosed || !(list || []).length;
        }

        function showError(msg) {
            if (!errBox) return;
            errBox.textContent = msg || '';
            errBox.hidden = !msg;
        }

        var pending, pendingQuery, timer;
        function stop() {
            if (timer) clearInterval(timer);
            timer = null;
            if (Chart.getChart(canvas)) chart.destroy();
        }

        // The box's fields as a query. Empty fields are left out, so the
        // helper's defaults apply.
        function formQuery() {
            var query = new URLSearchParams();
            if (form) new FormData(form).forEach(function (v, k) { v = String(v).trim(); if (v !== '') query.set(k, v); });
            query.set('Chart', cfg.chart);
            return query;
        }

        function load(force) {
            if (!document.body.contains(canvas)) return stop();   // box was removed or redrawn
            var query = formQuery();
            // A date picker can report one change twice (its own event and
            // the input's): don't restart a request that is already asking
            // for this.
            if (pending && pendingQuery === query.toString() && force !== true) return;
            if (pending) pending.abort();
            var thisRequest = pending = new AbortController();
            pendingQuery = query.toString();
            box.classList.add('external-chart-loading');

            fetch(RT.Config.WebPath + '/Helpers/ExternalChartData?' + query.toString(), {
                signal: thisRequest.signal,
                credentials: 'same-origin',
                headers: { 'Accept': 'application/json' }
            }).then(function (res) {
                return res.json().catch(function () {
                    // e.g. the login page after the session expired
                    throw new Error(cfg.messages.unreadable);
                }).then(function (data) {
                    if (!res.ok || data.error) throw new Error(data.error || ('HTTP ' + res.status));
                    if (!usable(data)) throw new Error(cfg.messages.unreadable);
                    return data;
                });
            }).then(function (data) {
                // An emptied date field shows the default the helper used.
                [['Start', data.start], ['End', data.end]].forEach(function (f) {
                    var input = form && form.elements[f[0]];
                    if (input && input.value.trim() === '' && f[1]) input.value = f[1];
                });
                showError('');
                showWarnings(data.warnings);
                apply(chart, data);
                chart.update();
            }).catch(function (e) {
                if (e.name !== 'AbortError') showError(e.message);
            }).finally(function () {
                if (pending === thisRequest) {
                    pending = null;
                    box.classList.remove('external-chart-loading');
                }
            });
        }

        if (form) {
            form.addEventListener('change', function () { load(); });
            form.addEventListener('submit', function (e) { e.preventDefault(); load(true); });
            // RT's date picker (Tempus Dominus) reports a picked date with
            // its own "change.td" event, which doesn't bubble.
            form.querySelectorAll('.datepicker').forEach(function (input) {
                input.addEventListener('change.td', function () { load(); });
            });
        }


        // The TSV button downloads what the fields say now.
        var download = document.getElementById(cfg.id + '-download');
        if (download) download.addEventListener('click', function () {
            var query = formQuery();
            query.set('Format', 'tsv');
            download.href = RT.Config.WebPath + '/Helpers/ExternalChartData?' + query.toString();
        });

        // The image: the chart as on the screen, drawn again for a moment at
        // EXPORT_WIDTH pixels across (a higher pixel ratio: the same layout,
        // only sharper) and, for the other mode than the page's, in that
        // mode's colours; then copied onto its background and put back as
        // it was. All in one task, so the screen never shows the change.
        // A pie's image: the part of the canvas with the pie, its legend
        // and the titles, plus a margin, centred on the canvas (where
        // Chart.js centres the titles and compactPie the pie and legend),
        // so the titles stay centred over them. { left, right }, in the
        // chart's own (CSS) pixels.
        var CROP_MARGIN = 16;
        function pieSpan() {
            var mid = chart.width / 2, half = 0;
            var reach = function (left, right) { half = Math.max(half, mid - left, right - mid); };
            chart.data.datasets.forEach(function (ds, i) {
                var meta = chart.getDatasetMeta(i);
                if (meta.hidden) return;
                meta.data.forEach(function (arc) { if (arc && arc.outerRadius) reach(arc.x - arc.outerRadius, arc.x + arc.outerRadius); });
            });
            var legend = chart.legend;
            if (legend && legend.options.display) (legend.legendHitBoxes || []).forEach(function (h) { reach(h.left, h.left + h.width); });
            var ctx = chart.ctx, h = Chart.helpers;
            ['title', 'subtitle'].forEach(function (k) {
                var o = chart.options.plugins[k];
                if (!o || !o.display || !o.text) return;
                ctx.save();
                ctx.font = h && h.toFont ? h.toFont(o.font).string : ctx.font;
                var w = ctx.measureText(String(o.text)).width;
                ctx.restore();
                reach(mid - w / 2, mid + w / 2);
            });
            if (!half) return null;
            half += CROP_MARGIN;
            return { left: Math.max(0, mid - half), right: Math.min(chart.width, mid + half) };
        }

        function exportPNG(mode, headers) {
            var page = backgroundOf(canvas);
            // The image's titles as "Show Headers" says (the box's put back after).
            var screenTitles = titlesOn, imageTitles = !!(titles && headers && (titles.text || periodText()));
            var look = (mode === 'dark') === isDark(page) ? null : LOOKS[mode === 'dark' ? 'dark' : 'light'];
            var background = look ? look.background : page;
            var d = Chart.defaults, arc = d.elements && d.elements.arc;
            var saved = { color: d.color, grid: d.scale.grid.color, border: d.scale.border.color, arc: arc && arc.borderColor,
                          under: chart.$externalChart.background, ratio: chart.options.devicePixelRatio };
            var out = document.createElement('canvas');
            // The chart's own colour settings changed for the image, each
            // put back as it was: removed if it wasn't set, or, with
            // `before`, set to the colour in use before. By its path from
            // the chart's options, looked up again when put back: Chart.js
            // rebuilds a scale's options object on each update (copying the
            // defaults' colours into it, so the defaults alone don't reach
            // them).
            var undo = [];
            function at(path) {
                var keys = path.split('.'), last = keys.pop(), obj = chart.config.options;
                keys.forEach(function (k) { if (!obj[k]) obj[k] = {}; obj = obj[k]; });
                return { obj: obj, key: last };
            }
            function set(path, value, before) {
                var p = at(path), had = Object.prototype.hasOwnProperty.call(p.obj, p.key), old = p.obj[p.key];
                p.obj[p.key] = value;
                undo.push(function () {
                    var q = at(path);
                    if (had) q.obj[q.key] = old;
                    else if (before !== undefined) q.obj[q.key] = before;
                    else delete q.obj[q.key];
                });
            }
            try {
                if (look) {
                    d.color = look.color;
                    d.scale.grid.color = look.grid;
                    d.scale.border.color = look.border;
                    if (arc) arc.borderColor = look.arc;
                    // The chart's options as given (chart.options resolves
                    // them, calling the scriptable ones as it reads).
                    var o = chart.config.options;
                    Object.keys(o.scales || {}).forEach(function (id) {
                        var sc = o.scales[id], now = (chart.scales[id] || {}).options || {};
                        var was = function (k) { var v = now[k] && now[k].color; return typeof v === 'string' ? v : undefined; };
                        // The value axes' numbers are tickColour's (the defaults' colour).
                        if (!(sc.ticks && typeof sc.ticks.color === 'function')) set('scales.' + id + '.ticks.color', look.color, was('ticks'));
                        set('scales.' + id + '.title.color', look.color, was('title'));
                        set('scales.' + id + '.grid.color', look.grid, was('grid'));
                        set('scales.' + id + '.border.color', look.border, was('border'));
                    });
                    set('plugins.title.color', look.color);
                    set('plugins.subtitle.color', look.color);
                    set('plugins.legend.labels.color', look.color);
                }
                chart.$externalChart.background = background;
                if (titles && imageTitles !== screenTitles) { titlesOn = imageTitles; fitTitles(); }
                // A pie's image is cut to its content; that part is drawn
                // EXPORT_WIDTH pixels across.
                var span = round ? pieSpan() : null;
                var across = span ? span.right - span.left : chart.width;
                chart.options.devicePixelRatio = EXPORT_WIDTH / across;
                chart.resize();
                chart.update('none');
                var scale = canvas.width / chart.width;
                out.width = Math.round(across * scale);
                out.height = canvas.height;
                var ctx = out.getContext('2d');
                ctx.fillStyle = 'rgb(' + background.join(',') + ')';
                ctx.fillRect(0, 0, out.width, out.height);
                ctx.drawImage(canvas, span ? Math.round(span.left * scale) : 0, 0, out.width, out.height, 0, 0, out.width, out.height);
            } finally {
                undo.reverse().forEach(function (f) { f(); });
                d.color = saved.color;
                d.scale.grid.color = saved.grid;
                d.scale.border.color = saved.border;
                if (arc) arc.borderColor = saved.arc;
                chart.$externalChart.background = saved.under;
                chart.options.devicePixelRatio = saved.ratio;
                chart.resize();
                chart.update('none');
                if (titles && titlesOn !== screenTitles) { titlesOn = screenTitles; fitTitles(); }
            }
            return out;
        }

        // The PNG button: saves the image, named as the TSV would be.
        var png = document.getElementById(cfg.id + '-png');
        var modes = document.getElementsByName(cfg.id + '-mode');
        // The Light/Dark choice starts on the page's own mode.
        var pageMode = isDark(backgroundOf(canvas)) ? 'dark' : 'light';
        Array.prototype.forEach.call(modes, function (r) { r.checked = r.value === pageMode; });
        if (png) png.addEventListener('click', function () {
            var mode = pageMode;
            Array.prototype.forEach.call(modes, function (r) { if (r.checked) mode = r.value; });
            var name = fileName(cfg.chart, shown) + '.png';
            var image = exportPNG(mode, headersBox ? headersBox.checked : true);
            var save = function (url) {
                var a = document.createElement('a');
                a.href = url;
                a.download = name;
                document.body.appendChild(a);
                a.click();
                a.remove();
            };
            if (image.toBlob) image.toBlob(function (blob) {
                var url = URL.createObjectURL(blob);
                save(url);
                setTimeout(function () { URL.revokeObjectURL(url); }, 10000);
            }, 'image/png');
            else save(image.toDataURL('image/png'));
        });

        if (cfg.refresh > 0) timer = setInterval(function () { load(true); }, cfg.refresh * 1000);
    }

    window.ExternalChart = { init: init };
})();
