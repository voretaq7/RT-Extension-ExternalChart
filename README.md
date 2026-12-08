# RT-Extension-ExternalChart

Dashboard charts for RT 6 of data from external databases, drawn with RT's
own Chart.js. Each chart box has Start and End date fields, and optional
dropdowns (filters) that change the query, that redraw it in place.
Tested on RT 6.0.4 with PostgreSQL 16.

The charts' queries are in the RT configuration (`%ExternalCharts`); the
database connections come from RT-Extension-ExternalDB. At your site, each
chart needs a small dashboard component that says which chart to draw and
how it looks.

```
lib/RT/Extension/ExternalChart.pm   config checks, Chart/Names/InGroup/Filters methods
html/Helpers/ExternalChartData      runs a chart's query: Start/End, filters, rows -> Chart.js data (JSON) or TSV
html/Elements/ExternalChartBox      the dashboard box: date fields, filter dropdowns, canvas, options (titles, PNG, TSV)
static/js/external-chart.js         draws the chart, refetches on a date or filter change
static/js/chartjs-plugin-annotation.min.js   draws reference lines (v3.1.0, MIT)
static/css/external-chart.css
etc/ExternalCharts.pm.example       an example %ExternalCharts
licenses/                           chartjs-plugin-annotation's license
```

A complete example (a demo database, its chart config, a dashboard
component, and browser tests) is in ExternalChart-Example.

## Installation

Requires RT 6 and RT-Extension-ExternalDB.

```sh
RTPATH=/opt/rt6 perl Makefile.PL
make
make install
```

1. In `RT_SiteConfig.pm`, after RT-Extension-ExternalDB and its
   `%ExternalDatabases`:

   ```perl
   Plugin('RT::Extension::ExternalChart');
   ```

2. Define `%ExternalCharts` (below). A separate file such as
   `etc/RT_SiteConfig.d/ExternalCharts.pm` keeps the queries apart from
   the rest of the configuration; RT reads every `.pm` file in
   `RT_SiteConfig.d/` after `RT_SiteConfig.pm`. Start from
   `etc/ExternalCharts.pm.example`.

3. Add a dashboard component for each chart in `local/html/Elements/`
   and add its name to `$HomepageComponents` (below).

4. Clear the Mason cache (`rm -rf $RTPATH/var/mason_data/obj`) and restart
   RT.

## Configuration

`%ExternalCharts` maps a chart name to its definition:

```perl
Set( %ExternalCharts,
    'returns-top-skus' => {
        title       => 'Top 5 SKUs by returns, per month',
        notes       => 'Units returned, by the month the return was received. '
                     . 'Each month ranks its own top 5 SKUs; "All other SKUs" is everything else. '
                     . 'Loaded nightly: the current month is partial.',
        database    => 'sales',            # a name in %ExternalDatabases
        labels      => 'period',
        series      => 'sku',
        value       => 'returns',
        rank        => 1,
        other       => qr/^AllOther/i,
        other_label => 'All other SKUs',
        cache       => 60,
        sql         => q{
            SELECT period, sku, returns
              FROM returns
             WHERE period BETWEEN TO_CHAR(CAST(? AS date), 'YYYY-MM')
                              AND TO_CHAR(CAST(? AS date), 'YYYY-MM')
          ORDER BY period, returns DESC
        },
        lines => [
            'Monthly average' => { stat => 'mean', of => 'totals' },
            '90th percentile' => { stat => 'p90',  of => 'totals', color => '#1F5FBFB3' },
        ],
    },
);
```

| Setting | |
|---|---|
| `title` | One line (at most 200 characters): the chart's title. The box shows it unless its component passes `Title`; REST2 lists it. Localized like filter labels. |
| `notes` | Text (at most 2000 characters) saying what the chart shows, for programs using REST2, such as an AI agent through MCP (see below). Not shown in the box. |
| `database` | Required. A name in `%ExternalDatabases`. |
| `sql` | Required. The query, with two placeholders: Start and End, in that order, as `YYYY-MM-DD`. The order of the rows is the order of the labels, so sort in SQL. |
| `labels` | Required. The column with the x-axis label (or pie slice name). |
| `values` | `[ { column => 'total', label => 'Returns' }, ... ]`: one dataset per column. Rows with the same label are added up. A column can have `axis => 'right'` (a second value axis, below), `color => '#RRGGBB'`, and `description => 'col'` (its own hover-text column, below). |
| `series`, `value` | One dataset per distinct value of the `series` column; 0 where a combination has no row. |
| `rank` | With `series`: one dataset per rank instead (see below). |
| `other`, `other_label` | With `rank`: series values matching the `qr//` go into a last, grey dataset, drawn at the bottom of each stack. `other_label` is its legend label and tooltip name; without it, both are the matching row's series value (see below). With `values`: labels matching it are added up into one last label, named `other_label` (or the first match), grey in a pie and in a one-column bar chart. |
| `description` | With `series`: the column with each row's hover text (see below). With `values`, put it on each column instead. |
| `lines` | Reference lines: `[ 'Label' => line, ... ]` (see below). |
| `filters` | Dropdowns that change the query: `[ name => { label, default, options } ]` (see below). |
| `allow` | `sub { my ($user) = @_; ... }`: who may see the chart. Default: any privileged user. |
| `cache` | Seconds to keep each chart/period/filter result, per RT server process. |

Each chart needs `values`, or `series` and `value`.

**`notes`** are for whoever reads the data without seeing the dashboard: a
script, a report, an AI agent (REST2 lists them, and the MCP tools pass
them on). Say what the box's title and legend can't: what is counted and
in what units, which date the period applies to (ordered, shipped,
received), what the series and "other" are, what a reference line is,
and caveats such as a nightly load or a partial current month. They are
shown as written (not localized) to every user who can see the chart, and
an AI agent reads them as part of its instructions, so write them as
plain facts about the data.

To restrict a chart to an RT group:

```perl
allow => sub { RT::Extension::ExternalChart->InGroup( $_[0], 'Finance' ) },
```

The definitions are checked when RT starts. Problems are logged, e.g.

```
[error]: External chart 'no-db': no database named 'nosuch' in %ExternalDatabases
[warning]: External chart 'bad-key': unknown setting 'colour'
```

A chart with an error returns "The chart … is not set up correctly." (500)
instead of running. `%ExternalCharts` is listed under Admin > Tools >
System Configuration, and can only be changed in the configuration files.

### Top N per period (`rank`)

For rows with the top SKUs of each period plus an "all others" row:

```
2025-12, OldSku1, 77        2026-01, SomeSKU1, 50
2025-12, OldSku2, 43        2026-01, SomeSKU2, 22
2025-12, OldSku3, 50        ...
2025-12, OldSku4, 42        2026-01, AllOtherSKUs, 72
2025-12, AllOtherOldSkus, 67
```

The SKUs differ from month to month, so the chart stacks by rank rather
than by SKU. Dataset `#1` is each month's largest SKU, `#2` the next, and
so on, sorted by value within each month. The rows matching `other` become
a last, grey dataset, whatever they are called in each month: in a stacked
chart it is the bottom layer of every stack, however large it is, so it
stays in one place (and one click on "All other SKUs" in the legend hides
it). The legend lists it last.

Its name, in the legend and the tooltip, is `other_label` if you set one.
If not, it's named like any SKU, by the matching row's `sku` value: the
legend shows the first matching row's, and each month's tooltip that
month's. That suits SQL that already adds the rest up into one row per
month with one name (`'Other SKUs'`, say). If `other` matches several rows
in a month (they're added up, so one name can't describe them) or
different names in different months, and there's no `other_label`, RT
logs a warning (once per chart per server process) and the chart is
drawn anyway: set `other_label`, or make the SQL return one row per month.

Without `other`, a row your SQL calls "Other" is ranked like any SKU: it
moves between ranks with its size, and its legend entry is a rank number.
Each
dataset carries the SKU names, one per month; the box shows them in the
tooltip and, with `SegmentLabels => 1`, on the segments themselves. A month
with fewer SKUs gets 0 and an empty name in the missing ranks.

**As a pie or doughnut** (the box's `Type`), rank and series data are
drawn a ring per label, a wedge per rank (or series value), with the rows
matching `other` a grey wedge named after `other_label`, listed last in the
legend, where a click hides it in every ring:

- **one label** (a single period, `labels => 'period'`, the SKUs as the
  `series`): one ring, a wedge per SKU, named after it;
- **several labels** (three months, say): a ring per month, the first
  outermost, each split by rank: `#1`, `#2`, ... and "All other SKUs", each
  in the same colour in every ring. Hovering a wedge shows the month, then
  that month's SKU at that rank, its value and description. A rank a month
  doesn't have has no wedge in its ring. A series chart without `rank` is
  the same, a wedge per SKU.

A pie of `values` columns is a ring per column (the first outermost), a
wedge per label, as Chart.js draws it. With `other`, the labels it
matches are added up into one wedge, last and grey in every ring (and
grey in a bar chart of one column; with several columns, just the last
label). The chart's JSON says which it is:
`"layout": "rank"`, `"series"` or `"values"`; the box goes by that, and
data without one is an error ("Could not read the chart data").

**`labels` and `series` the same column** (`labels => 'sku'`,
`series => 'sku'`: one row per SKU) makes each label its own series value,
so the chart is drawn as the values chart it amounts to,
`values => [ { column => 'returns', description => 'description' } ]`,
keeping `other` and `other_label` (`rank` has no effect). RT logs a
warning when it starts, and the box shows one above the chart, to
everyone who sees it (REST2 and MCP results carry it as `warnings`): use
`values` instead. A values chart with `other` gets a warning the same
way, as adding labels up may lead to unexpected results (reference lines
and statistics count them as one label, and a label the pattern matches
by mistake is hidden in it). The box's close button hides its warnings
for the rest of the page view.

A values chart with `other` also has `"other_index"`, the index in
`labels` of the "other" label; results may have `"warnings"`, text about
the chart's definition (shown in the box).

### Hover text (`description`)

A column of text to show in the tooltip, under a segment's, wedge's or
point's name and value. The text is about that one point, so it comes from
the row that point came from.

**Series and rank charts** (a stacked bar of SKUs, say) name one column
for the whole chart. Each bar segment shows its own row's text:

```perl
sql => q{
    SELECT r.period, r.sku, s.description, SUM(r.returns) AS returns
      FROM returns r
 LEFT JOIN skus s ON s.sku = r.sku
     WHERE ...
  GROUP BY r.period, r.sku, s.description
  ORDER BY r.period, returns DESC
},
series      => 'sku',
value       => 'returns',
rank        => 1,
description => 'description',
```

Hovering OldSku2's segment shows "OldSku2: 43", then "Matte Black
Sprockets".

**Values charts** (lines, or a pie) pair each value column with its own
text column, so a row can explain each of its numbers separately:

```perl
# period | shipments | shipments_note | error_rate | errors_note
values => [
    { column => 'shipments',  label => 'Shipments',  description => 'shipments_note' },
    { column => 'error_rate', label => 'Error rate', description => 'errors_note', axis => 'right' },
],
```

Each point on the Shipments line shows its row's `shipments_note`, and
each Error rate point its `errors_note`. A pie is a values chart with one
column: `values => [ { column => 'returns', label => 'Returns',
description => 'description' } ]` gives each wedge its row's text. A
chart-wide `description` on a values chart is a configuration error
(which column would it describe?).

- **Blank or NULL** shows nothing extra: the tooltip is as before.
- **Line breaks** in the text start new tooltip lines. Long lines wrap
  at word breaks at about 60 characters.
- **Several rows in one point** (rows with the same label, added up)
  show each different text once, one per line, in row order. To combine
  notes yourself, do it in SQL (e.g. PostgreSQL's
  `STRING_AGG(note, E'\n')`).
- **The "Other" layer** (`other`) has no text: it merges many rows.
- **HTML** isn't a risk. Chart.js draws the tooltip on the canvas, so
  markup shows as plain text.
- **The TSV download** leaves the text out: it's hover text, not data.

### Reference lines (`lines`)

`lines` is a list of label => line pairs, drawn in that order as dashed
lines across the chart. Each line's value is in an arrow tag on the
value axis, pointing at the line, and its label is in the legend, which
switches it on and off (below). A line is one of three kinds:

```perl
lines => [
    # A number: a fixed line (also { value => 250 }).
    'Limit' => 250,

    # A statistic of the chart's own numbers, worked out after the query.
    'Monthly average' => { stat => 'mean', of => 'totals' },
    '90th percentile' => { stat => 'p90',  of => 'totals' },
    'Median SKU'      => { stat => 'median', of => 'values' },
    'Largest #1'      => { stat => 'max',  of => '#1' },

    # A query returning one value. Placeholders, if any, are Start and End.
    'All-time mean'   => { sql => q{ SELECT AVG(t) FROM (SELECT SUM(returns) AS t
                                       FROM returns GROUP BY period) months } },
],
```

**Statistics.** `stat` is `mean`, `median`, `min`, `max`, or a percentile
`p0` … `p100` (`p90`, `p99.5`). Percentiles are linearly interpolated, the
same as PostgreSQL's `percentile_cont` and Excel's `PERCENTILE.INC`, so a
line matches what you'd get checking it in SQL or a spreadsheet. `of` is:

- `totals`: each label's total, i.e. the height of each stacked bar;
- `values`: every number on the chart;
- a dataset's label (`#1`, `All other SKUs`, a `values` column's label):
  that dataset's numbers.

`values` and a dataset leave out the 0s that the layouts fill in for
missing combinations (a rank a month doesn't have, a series with no row
for a label), so they don't drag a minimum or percentile down. A statistic
over very few numbers isn't very meaningful (with three months, `p90` is a
point between the two largest), so label such lines plainly.

**Queries.** For figures the chart's rows don't contain: an average before
a top-N cut, a target from another table. The query runs on the chart's
database after the chart's own query; if it has placeholders, the first is
bound to Start and the second to End, as `YYYY-MM-DD`. It's cached with the
chart.

**Axis.** On a chart with two value axes (below), a line is drawn
against the axis of the dataset its `stat` is `of`, so a statistic of a
right-axis column goes on the right by itself. Otherwise it's on the
left; `axis => 'right'` puts a fixed or `sql` line on the right.

**Colour.** Each line can have `color`, `#RRGGBB` or `#RRGGBBAA` (with
opacity), used for the line, its tag and its legend entry, all at the same
opacity. The default is `#FF0000B3`: red, 70% opaque.

**Value tags.** Each shown line's value sits in an arrow-shaped tag on the
value axis, its point touching the line where it starts. The tag is the
line's colour at the line's opacity. A scale number the tag would cover
is left out (and comes back when the line is switched off), and the axis
widens if a tag is wider than its numbers. The tag's text is white or
dark: the tag's colour is mixed with what's behind it (the page
background, so a dark theme counts) by its opacity, and the text is dark
if that colour's brightness (0.299 R + 0.587 G + 0.114 B) is over 150 of
255, otherwise white. So a 70% red tag gets white text, a 30% red tag on
white gets dark text, and the same 30% red on a dark page gets white.

**Switching lines on and off.** The legend lists the datasets as boxes,
then each line as a short dashed line in its colour with its label.
Clicking a line's entry hides or shows that line, and strikes the entry
through while it's hidden; clicking a dataset's entry hides the dataset,
as in any Chart.js chart. A hidden line no longer stretches the value
axis, so hiding a line above the bars lets the axis shrink back. The
state lasts through redraws (a date or filter change, Refresh) but not a
page load. A line with `hidden => 1` starts switched off:

```perl
'Target' => { value => 250, hidden => 1 },
```

and a component with `Lines => 0` starts them all off. A chart with a
single dataset (bars coloured one by one) had no legend; with lines it
has one listing just the lines. Emailed dashboards show the lines as they
start.

The statistics are worked out on the server from all the chart's data:
hiding a dataset in the legend doesn't change them. With "All other SKUs"
hidden, "Monthly average" is still the average of the full stacks.

A line with no value isn't drawn or listed: no numbers to take a
statistic of, a NULL from a query, a query that failed, or an `of` that
names no dataset. The last two are logged; the chart itself is still
drawn. Mistakes in the definition (an unknown `stat`, `stat` without
`of`, a colour that isn't hex, `hidden` other than 0 or 1) are reported
when RT starts, like the chart's other settings.

The Helper returns the lines with their values:

```json
"lines": [ { "label": "Monthly average", "value": 197, "color": "#FF0000B3" },
           { "label": "90th percentile", "value": 256.4, "color": "#1F5FBFB3" },
           { "label": "Target", "value": 250, "color": "#FF0000B3", "hidden": true } ]
```

The box draws them with chartjs-plugin-annotation (bundled; it registers
itself with RT's Chart.js), on bar and line charts, and stretches the value
axis to include a line if needed. Segment names are drawn after the lines,
with an outline in the segment's colour, so a line crossing a name stops
short of its letters. The tag uses the box's `NumberFormat` (so 256.4
shows as 256 with `maximumFractionDigits => 0`). Everything is
drawn on the canvas, so it appears in emailed dashboards too, and a date
or filter change updates the lines along with the data.

### Two value axes

For two measures on different scales on one chart, e.g. shipments (in
the thousands) and the shipment error rate (under 5%), put one on a
second value axis on the right. In the definition, the column says so:

```perl
'shipments-error-rate' => {
    database => 'sales',
    labels   => 'period',
    values   => [
        { column => 'shipments',  label => 'Shipments',  color => '#1F78B4' },
        { column => 'error_rate', label => 'Error rate', color => '#E6550D', axis => 'right' },
    ],
    sql => q{
        SELECT period, SUM(shipments) AS shipments,
               100 * CAST(SUM(errors) AS numeric) / NULLIF(SUM(shipments), 0) AS error_rate   -- 0.63 = 0.63%
          FROM shipments
         WHERE period BETWEEN TO_CHAR(CAST(? AS date), 'YYYY-MM')
                          AND TO_CHAR(CAST(? AS date), 'YYYY-MM')
      GROUP BY period ORDER BY period
    },
    lines => [
        'Average error rate' => { stat => 'mean', of => 'Error rate' },     # right: of a right-axis column
        'Error rate target'  => { value => 1, axis => 'right' },            # 1%
    ],
},
```

and the component gives each axis a title and number format (`Axes`,
below). The rate here is a percent number (0.63 means 0.63%), so its
format is `{ style => 'unit', unit => 'percent' }`, which adds the `%`
without multiplying. (A rate stored as a fraction, 0.0063, would take
`style => 'percent'`, which multiplies by 100.)

- **Lines or bars.** The box's `Type` applies to both (`line` for two
  lines). Each axis fits its own data and starts at 0 unless its `Axes`
  settings say otherwise.
- **Shared gridlines.** The two axes always have the same number of
  steps, so each right-axis number sits on a left-axis gridline, and the
  gridlines (drawn by the left axis only) serve both. Normally the left
  axis keeps Chart.js's own ticks and the right takes the smallest
  "nice" step (1, 1.5, 2, 2.5, 3, 4, 5, 6 or 8 × a power of ten) that
  covers its data in that many steps, from 0 (or below its lowest
  value): with shipments 0–14,000 in 7 steps and a highest rate of
  1.17%, the right axis is 0–1.4% in 0.2% steps.
- **A fixed `Max`** (see `Axes`) makes that axis lead: its range is
  divided into nice steps, as many as come nearest the left's own count,
  and the other axis fits that many. With `Max => 5` on the right and
  shipments up to 13,258, that's 0–5% in 1% steps against 0–15,000 in
  3,000s; for Division 2 (up to about 4,700 shipments, which Chart.js
  would mark in 10 steps) it's 0.5% steps against 500s. With both axes
  fixed, the left divides its range and the right takes the same number
  of equal steps, which may not be round numbers. The axes are aligned
  only while both have a dataset shown.
- **Colours.** RT's default colour scheme starts with a light and a dark
  blue, which are hard to tell apart as two lines. A column's `color`
  sets its own; when any column has one, the others take the scheme's
  colours in order.
- **Reference lines** on the right axis have their tags on the right edge,
  pointing left, with the same rules as on the left (the line's colour
  and opacity, scale numbers under a tag left out, the axis widened to
  fit).
- **The legend.** Hiding the only dataset on the right axis hides the
  axis and its lines; showing it brings them back.
- **The TSV** has a column per dataset, as for one axis; the axis isn't
  in it.
- `axis` is only for the `values` layout. `series` and `rank` datasets
  are all one measure, on the left.

### Filters (`filters`)

A filter is a dropdown in the box that swaps a piece of the query, e.g.
"which division". Each option's SQL comes from the definition and goes in
place of a `{name}` marker in `sql` (and in `sql` lines), in brackets. The
browser only ever sends the option's key:

```perl
my %division = (
    label   => 'Division',
    default => 'all',                      # default: the first option
    options => [
        all  => { label => 'All divisions', sql => '1=1' },
        div1 => { label => 'Division 1',    sql => q{productline IN ('Widgets', 'Gadgets')} },
        div2 => { label => 'Division 2',    sql => q{productline IN ('Sprockets', 'Cogs')} },
    ],
);

Set( %ExternalCharts,
    'returns-top-skus' => {
        ...
        filters => [ division => \%division ],
        sql     => q{
            SELECT period, sku, SUM(returns) AS returns
              FROM returns
             WHERE period BETWEEN TO_CHAR(CAST(? AS date), 'YYYY-MM')
                              AND TO_CHAR(CAST(? AS date), 'YYYY-MM')
               AND {division}
          GROUP BY period, sku
          ORDER BY period, returns DESC
        },
    },
);
```

With Division 2 chosen, the query PostgreSQL gets ends
`AND (productline IN ('Sprockets', 'Cogs'))`, with Start and End still
bound as `$1` and `$2`. A config file is Perl, so a filter several charts
use can be a variable, as here. A chart can have several filters, each
with its own marker.

- **Names and keys.** A filter's name is letters, digits and `_`, and not
  `Chart`, `Start` or `End`; it is also the Helper's parameter
  (`division=div2`). Option keys are letters, digits, `_`, `-` and `.`.
- **Checked when RT starts:** every `{word}` in the chart's SQL (and its
  `sql` lines) must be a filter, every filter must be used, every option
  needs a `label` and `sql`, and `default` must be one of the options.
  So a one-element PostgreSQL array literal such as `'{x}'` needs writing
  as `ARRAY['x']`.
- **In the Helper**, a missing or empty parameter means the default; a key
  that isn't one of the options returns a 400 error (`Division: "x" is
  not one of the choices.`) and nothing runs. The choices used are echoed
  as `"filters": { "division": "div2" }`. Results are cached per choice.
- **Lines** follow the filter: statistics are taken over the filtered
  chart, and `sql` lines get the same substitution.
- **Access** is the chart's `allow`; there is none per option. Any user
  who can see the chart can ask for any of its options.

## Dashboard components

RT dashboards show components by name from `/Elements`, without
arguments, so each chart needs a small component at your site, e.g.
`local/html/Elements/ExternalReturnsTopSkus`:

```
<& /Elements/ExternalChartBox,
    Chart         => 'returns-top-skus',  # a name in %ExternalCharts
    Title         => loc('Returns: top SKUs by month'),   # default: the chart's title
    Type          => 'bar',               # bar | line | pie | doughnut
    Stacked       => 1,                   # bar/line: stack the datasets
    Height        => 340,                 # px
    NumberFormat  => { maximumFractionDigits => 0 },   # Intl.NumberFormat options
    Refresh       => 0,                   # seconds (minimum 30); 0 = only on change
    SegmentLabels => 1,                   # bar: write each segment's name on it
    Lines         => 1,                   # 0: reference lines start switched off
    Filters       => { division => 'div2' },           # starting choice; default: the filter's default
    ShowFilters   => 1,                   # 1 all | 0 none | [ 'division' ]: which dropdowns to show
    Download      => 1,                   # 0: no PNG and TSV downloads
    Legend        => 'bottom',            # top | bottom | left | right
    Axes          => {                    # bar/line: each value axis (optional)
        left  => { Title => loc('Shipments') },
        right => { Title => loc('Error rate'),
                   NumberFormat => { style => 'unit', unit => 'percent', maximumFractionDigits => 2 },
                   Max => 5 },
    },
    # Start => '2026-01-01', End => '2026-06-30',      # default: trailing year
&>
```

**Title.** Without `Title`, the box shows the chart's `title` (none if the
chart has no `title`). `Title => ''` leaves the box untitled either way.

**Layout.** The dates, the filters and the Refresh button are in a row
above the chart. Under it, a closed "Options" section (an HTML
`<details>`) holds the downloads: the image's "Show Headers" and
Light/Dark choices, PNG and TSV (see Downloads). 
`Legend` places the chart's legend: `top`,
`bottom` (the default), `left` or `right`, as in Chart.js; anything else is
`bottom`. A pie or doughnut with its legend `left` or `right` has the
legend right beside it, the two centred together, rather than the pie in
the middle of the box and the legend at its edge.

**Titles.** The box's heading is the chart's title, on the dashboard and
in emailed dashboards; the chart itself has none. The downloaded PNG can
have the title and period drawn on it (see Downloads).

**Filters.** Each of the chart's filters is a dropdown next to the dates,
starting on the component's `Filters` choice, else the filter's default;
changing it redraws the chart. A filter that `ShowFilters` leaves out has
no dropdown and stays on its starting choice. RT gives dashboard
components no arguments, and two copies of one component on a dashboard
are identical, so to show the same chart for different choices, make a
component per choice:

```
%# local/html/Elements/ExternalReturnsDivision1: always Division 1
<& /Elements/ExternalChartBox, Chart => 'returns-top-skus',
   Title => loc('Returns: Division 1'), Type => 'bar', Stacked => 1,
   Filters => { division => 'div1' }, ShowFilters => 0 &>
```

Choices aren't remembered: each page load starts on the component's
choice.

**Axes.** For each value axis (`left`, and `right` when the chart has
right-axis datasets): `Title`, shown along the axis; `NumberFormat`, for
its scale numbers, tooltips and line tags (default: the box's
`NumberFormat`); `BeginAtZero` (default 1); `Min` and `Max`, fixed ends
(default: fit the data). A fixed `Max` keeps the scale the same from
period to period, e.g. `Max => 5` for a rate (as a percent) that's never
over 5%. `Min` defaults to 0 for this.

**Downloads.** The box's options (under the chart) have two downloads.

The **PNG** button saves the chart as an image: what the box shows (the
legend, the reference lines, the datasets and lines that are switched
on), 1200 pixels wide and as tall as the chart's proportions make it, so
it's sharp whatever the box's size. With **Show Headers** checked (as it
starts) the image has the box's title and the period at the top (e.g.
"2025-12-01 to 2026-12-01"), the plot keeping its size; unchecked, it has
neither. With no title (`Title => ''` and no chart `title`), only the
period. A pie's image is cut to the pie, its legend and the titles (with
a small margin, the titles centred over them) and that is drawn 1200
pixels wide, so it has no wide empty sides. The
**Light** and **Dark** choice beside it sets the image's background,
starting on the page's own: in that mode the image looks as the box does
on the screen, on the card's colour; in the other the text and gridlines
are drawn in that mode's colours (light: white, Chart.js's grey text;
dark: `#212529`, the example dark theme's text and gridlines). The file is
named like the TSV, e.g. `returns-top-skus_div2_2025-11-18_2026-11-18.png`.

The **TSV** button downloads the chart's
data as a spreadsheet, for whatever dates and filters are in the box when
it's clicked (the Helper with `Format=tsv`). The file is named
`<chart>_<filter choices>_<start>_<end>.tsv`, e.g.
`returns-top-skus_div2_2025-11-18_2026-11-18.tsv` (tabs shown as `→`):

```
period → #1 sku   → #1 → #2 sku   → #2 → All other SKUs
2025-12 → OldSku2  → 43 → OldSku4  → 42 → 27
2026-01 → SomeSKU2 → 22 → SomeSKU4 → 8  → 42
2026-02 → NewSKU9  → 45 →          →    → 33
```

- **Laid out like RT's own spreadsheet export** (`/Search/Results.tsv`):
  tab-separated, one line per row ending `\n`, no quoting; a tab inside
  a value becomes four spaces and a line break a space; text starting
  with `-`, `+`, `=`, `@` or `"` gets a space in front so a spreadsheet
  takes it as text rather than a formula (numbers are left alone, so a
  negative number stays a number). Sent as `application/vnd.ms-excel`,
  as RT does. Unlike RT's, the file starts with a UTF-8 byte order mark,
  so Excel opens non-ASCII text correctly.
- **Columns:** the label column, headed by its name in the query; then
  each dataset, headed by its label, after a column of each segment's
  name (`#1 sku`) for ranked datasets.
- **Numbers as the database returned them**: a `numeric(12,2)` column
  gives `77.00`, not `77`. Where the chart adds rows up (several rows for
  one label and series), the cell is the sum.
- **No row, no value.** A combination the query didn't return (a rank a
  month doesn't have, a series with no row for a label) is an empty cell,
  where the chart draws 0. A NULL from the database is empty too.
- **No reference lines**: they're worked out from the data, not data.

`Download => 0` leaves the download buttons out.

Then add its name to `$HomepageComponents`. Copy RT's default list from
`RT_Config.pm` and append it:

```perl
Set($HomepageComponents, [ qw(QuickCreate QueueList ... SavedSearchSelectUser
    ExternalReturnsTopSkus) ]);
```

Keep these components in `local/html/Elements/`, not in this extension's
directory, so that reinstalling the extension doesn't touch them.

## How it works

1. **First draw.** The box calls the Helper *as a component*:
   `$m->comp('/Helpers/ExternalChartData', Chart => ..., Start => ..., End => ...)`.
   The Helper returns a Perl hashref (`return $result if defined
   wantarray`) instead of printing JSON, so there is no HTTP request. The
   box passes the data to `ExternalChart.init()` in `external-chart.js`,
   which draws the chart immediately. RT's own `/Helpers/Autocomplete/*`
   use the same pattern.
2. **A date or filter change, or the ↻ button.** `external-chart.js`
   calls `fetch('/Helpers/ExternalChartData?Chart=...&Start=...&End=...&division=...')`
   with every field of the box's form (the dropdowns, and hidden fields for
   filters without one). Same
   Helper, same code, this time returning JSON. It then replaces the
   chart's `labels` and `datasets` and calls `chart.update()`.

`external-chart.js` and `external-chart.css` are added to RT's combined
JavaScript and CSS (`RT->AddJavaScript`, `RT->AddStyleSheets`), so the
browser loads them once rather than once per box.

The Helper itself is thin: the work (dates, filters, `allow`, the cache,
the query, the rows turned into datasets, the reference lines, the TSV) is
done by `RT::Extension::ExternalChart->Data` and `->TSV`, which the REST2
endpoints below use too. The Helper adds the web side: the HTTP status,
the content type and the download.

## REST2 API

The charts' data is also available from RT's REST 2.0 API, for scripts and
other programs (an MCP server, a reporting tool). Like any REST2 call, it
needs an RT auth token (or another REST2 login), and runs as that user.

**The charts:** `GET /REST/2.0/externalcharts`

```json
{
   "count" : 1,
   "items" : [
      {
         "name" : "returns-top-skus",
         "title" : "Top 5 SKUs by returns, per month",
         "notes" : "Units returned, by the month the return was received. Each month ranks its own top 5 SKUs; \"All other SKUs\" is everything else. Loaded nightly: the current month is partial.",
         "filters" : [
            { "name" : "division", "label" : "Division", "default" : "all",
              "options" : [ { "key" : "all",  "label" : "All divisions" },
                            { "key" : "div1", "label" : "Division 1" },
                            { "key" : "div2", "label" : "Division 2" } ] }
         ],
         "_url" : "https://rt.example.com/REST/2.0/externalchart/returns-top-skus"
      }
   ]
}
```

Only the charts the user may see are listed: charts whose `allow` says no,
and charts whose definition has a problem, are left out. `title` and
`notes` are there only when the chart has them. The SQL, the database and
the `allow` code are never sent.

**A chart's data:** `GET /REST/2.0/externalchart/NAME?Start=...&End=...&<filter>=<key>`

The same JSON the dashboard box gets from the Helper: `chart`, `start`,
`end`, `filters`, `labels`, `datasets`, `lines` (see "How it works" and
`RT::Extension::ExternalChart->Data`). `Start`, `End` and the filters work
as in the box: not given, the trailing year and each filter's default.

```
curl -H 'Authorization: token 1-14-0123456789abcdef' \
  'https://rt.example.com/REST/2.0/externalchart/returns-top-skus?Start=2026-01-01&End=2026-06-30&division=div1'
```

Errors have the Helper's status codes (404 unknown chart, 403 `allow`
refused, 400 bad dates or filter choice, 500 a problem in the chart's
definition, 502 the query failed) and its body, `{"error": ..., "start":
..., "end": ..., "filters": ...}`, plus `"message"` (the same text), as
REST2's own errors have it.

Unprivileged users get 403 from both, as RT's `/Helpers/` (and so the
dashboard box's data) are for privileged users only. Both are `GET` (and
`HEAD`) only. There is no TSV download through REST2.

The endpoints are found by REST2 itself (the extension ships
`RT::REST2::Resource::ExternalCharts` and `::ExternalChart`); there is
nothing to configure. REST2 is on by default in RT 6 (`$EnableREST2`).

For AI assistants, `mcp/` has tools for Best Practical's mcp-server-rt
that use these endpoints: see [mcp/README.md](mcp/README.md).

## Start and End

`Start` and `End` are arguments of the Helper, with the trailing year
(today − 12 months to today) as their defaults. They are read with
DateTime::Format::Natural, in the user's time zone, with slashes month
first (US). Besides `YYYY-MM-DD`, which is what the box's date picker
sends, a direct call or a component can use e.g. `01/15/2026`,
`yesterday`, `12 months ago`, `last month` or `next friday`. The query
gets the two dates as `YYYY-MM-DD`.

- **Defaults.** "Today" is in the user's time zone: their RT preference,
  else RT's `$Timezone`, else UTC. 29 February goes back to 28 February.
  The first draw and emailed dashboards use the defaults unless the
  component passes its own `Start`/`End`. The box leaves an emptied date
  field out of its request, so the default applies, and fills the field in
  with the date used.
- **Relative dates** (`yesterday`, `12 months ago`) are relative to the
  user's today. A time of day (`now`) is dropped: only the day counts.
  `last month` means the first of last month.
- **Slashes are month first**: `01/02/2026` is 2 January, and
  `13/01/2026` is an error.
- **Checked first.** A value DateTime::Format::Natural can't read (`foo`,
  an impossible date like `2026-02-30`, an empty `Start=`), or a `Start`
  after `End`, returns a 400 error with a message the box shows, e.g.
  `End: "foo" is not a date.` The query doesn't run.
- **Echoed.** Every result, errors included, has `start` and `end`: the
  dates used, as `YYYY-MM-DD`.
- **In the box** they are RT's own date picker. Picking or typing a date
  redraws the chart with one request.

## Security

- `/Helpers/` is only open to privileged users. Any privileged user can
  call a chart's URL directly, whether or not the box is on their
  dashboard. For restricted data, set `allow` on the chart.
- `Start` and `End` are checked to be real dates before the query runs,
  and the query binds them as placeholders. Chart names and filter keys
  are only looked up in the configuration; nothing from the request
  reaches the SQL text. The SQL a filter adds is the configured option's.
- The TSV download is the same data as the JSON, under the same checks
  (`allow`, dates, filters). Text from the database that a spreadsheet
  would take for a formula gets a leading space, as in RT's own export.
- The REST2 endpoints run the same code under the same checks, as the
  token's user, and refuse unprivileged users as the Helper does. For a
  program, use a token of a dedicated RT user that can see only the
  charts it needs (`allow`).
- Use a read-only database user (and `ReadOnly => 1` in
  `%ExternalDatabases`).
- RT checks requests for cross-site forgery. The box's `fetch()` comes
  from an RT page and passes. Pasting a Helper URL with arguments into the
  address bar shows RT's CSRF warning instead; that's expected.

## Behaviour

- **Lazy loading.** On a dashboard, RT draws the box frame first and
  fetches the box body from `/Views/Component/<component>`. The chart and
  its data come in that request.
- **The form opts out of htmx** (`hx-boost="false"`); otherwise htmx would
  take over the Refresh button and reload the dashboard.
- **Errors.** The Helper returns a 4xx/5xx status with `{"error": ...}`,
  which the box shows above the chart; the previous chart stays. If the
  database is unreachable when the box is first drawn, the box shows only
  the message. A non-JSON reply (e.g. the login page after the session
  expires) shows "Reload the page". Status codes: 404 unknown chart, 403
  `allow` refused, 400 bad dates or filter choice, 500 a problem in the chart's definition,
  502 the query failed. 500 and 502 are logged.
- **Emailed dashboards** (`$EmailDashboardIncludeCharts`): the chart is
  captured as an image, segment labels included, under the box's title.
  The email uses the default period and the
  component's filter choices; the fields appear but don't work. The
  image's width is the mailer's headless browser window (RT's
  `@ChromeLaunchArguments` `--window-size`, default 2560x1440): a
  narrower window, e.g. `--window-size=1100,1440`, gives images closer to
  a mail client's width.
- **Colours** come from `$JSChartColorScheme`; an `other` layer is grey.
- **chartjs-plugin-annotation** is added to RT's combined JavaScript, so
  it is registered for RT's own charts too. It does nothing to a chart
  without annotations.
- **Cache.** Per RT server process and per Start/End and filter choice. For slow queries
  shared by many users, use a shared cache instead.

## Tests

`claude-tests/ranked.t` tests what ranked charts (`series` with `rank`)
make of a query's rows: the ranks, and the `other` dataset's values, its
name with and without `other_label`, the warning when `other` matches
several rows in a label or different values, and its TSV column. It needs
neither RT nor a database (it stands in for the little of RT the module
uses when loaded):

    prove -v claude-tests/ranked.t

`claude-tests/pie.js` draws rank, series and values data (made by the
module's own code, as in `ranked.t`) as pies and doughnuts in a browser,
with RT's own Chart.js and colour scheme plugin and this extension's
JavaScript, and checks what was drawn. One ring: 11 wedges, for `labels`
and `series` the same column (drawn as a values chart) and for one period
with the SKUs as the series, with and without `other`. Several rings: three months ranked with and without `other`, and
as a series chart: a ring per month in order, each month's values by rank,
a missing rank or SKU leaving no wedge, each rank or SKU one colour in
every ring and in the legend, the grey `other` wedge in every ring, and the
tooltips (the month, that month's SKU, value and description). Two values
columns are two rings coloured by label; with `other`, the matching labels
are one grey wedge, last, in both rings, grey as the one bar of a
one-column bar chart and not in a two-column one. A reload's warnings are
shown in the box, one per line, and cleared by the next; the close button
hides them for the rest of the page view, reloads included. Data without a
`layout` (on the first draw or a reload) is an error, with nothing drawn.
A click on "All other SKUs" in the legend hides it (in every ring), and the same data as a bar chart is
unchanged. With the legend at the side (left or right) it sits beside the
pie, the two centred together and the pie as large as the height allows,
and its entries can still be clicked; at the bottom it is unchanged. It
needs RT's static files (RTPATH) and Playwright, but not a
running RT:

    RTPATH=/opt/rt6 node claude-tests/pie.js

`claude-tests/charts.js` draws bar and line charts in a browser the way
`pie.js` does (data and reference lines from the module's own code; RT's
Chart.js and colour scheme plugin, this extension's JavaScript and
annotation plugin; no running RT), and checks what was drawn: a stacked
bar of ranked data with "All other SKUs" at the bottom of every stack and
last in the legend, a click on it hiding it; segment labels; grouped bars;
reference lines (the mean and 90th percentile of the totals with their
colours, their tags, in the legend as dashed lines, switched off and on
there, `hidden` and `Lines => 0` starting off); a line chart on two value
axes (each dataset on its axis in its colour, the right axis without its
own gridlines, both titles and number formats, the tooltip's format, lines
on the right axis, hiding a dataset taking its lines); one dataset
coloured bar by bar; the legend at each position; no titles on the box
(any CanvasTitle ignored); the PNG download (1200 pixels wide in the
chart's proportions, its name, each background, "Show Headers" adding the
titles with the plot keeping its size or leaving them out, hidden
datasets left out, a pie cut to its content with the titles centred over
it, and the box on the screen unchanged afterwards):

    RTPATH=/opt/rt6 node claude-tests/charts.js

`claude-tests/externalchart.t` tests the extension's Perl code against an RT
install, with nothing but this extension: no external database is
contacted, and RT::Extension::ExternalDB doesn't need to be installed.

    RTPATH=/opt/rt6 prove -v claude-tests/externalchart.t

It creates a few users, groups and auth tokens (named "ExternalChart test
...") in RT's database and disables or deletes them afterwards, so run it
against a test RT. It covers the statistics behind reference lines (mean, median, min, max and
percentiles, matching PostgreSQL's `percentile_cont`), filling `{filter}`
markers, how filters and lines are read from a definition (defaults, order,
colours, axes), `Chart` and `Names`, every problem the configuration check
reports, what the startup check logs (including the warnings for `labels`
and `series` the same column and for `other` with `values`), `InGroup`, `Data` and `TSV` up to
the query (default and relative dates in the user's time zone, filter
choices, `allow`, every error status, a database that can't be opened),
and the REST2 endpoints through REST2's own PSGI app with an auth token
(the list, every error status, `allow`, unprivileged users, no token,
methods). Database charts run end to end with RT::Extension::ExternalDB's
connection stood in for by an in-memory SQLite database (DBD::SQLite,
installed with RT's SQLite support; the subtest is skipped without it): real SQL through every layout (a ranked chart with `other`,
descriptions, a filter and every kind of line, `sql` lines with and
without placeholders and `{filter}`; a series chart; a values chart with a
right axis and descriptions; `labels` and `series` the same column, drawn
as a values chart with its `other` and both warnings, also from the cache,
in the TSV and through REST2; a values chart with `other` and no
`other_label`, and its warning), Start and End bound to the two placeholders
in order, the TSV with the database's own numbers (`77.00`), the cache, a
failing query, no connection, and REST2's data of a database chart.

# AI

This extension was coded with assistance from Claude & manually reviewed.
