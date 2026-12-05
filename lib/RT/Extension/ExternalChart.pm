package RT::Extension::ExternalChart;

use strict;
use warnings;

our $VERSION = '6.0.3';

use DateTime ();
use List::Util ();
use Scalar::Util ();

# chartjs-plugin-annotation 3.1.0 (MIT) draws reference lines. Its browser
# build registers itself with Chart.js, which RT loads before these.
RT->AddJavaScript( 'chartjs-plugin-annotation.min.js', 'external-chart.js' );
RT->AddStyleSheets('external-chart.css');

=head1 NAME

RT::Extension::ExternalChart - Dashboard charts of data from external databases

=head1 SYNOPSIS

In F<RT_SiteConfig.pm>, after RT::Extension::ExternalDB:

    Plugin('RT::Extension::ExternalDB');
    Plugin('RT::Extension::ExternalChart');

The charts, e.g. in F<etc/RT_SiteConfig.d/ExternalCharts.pm>:

    Set(%ExternalCharts,
        'returns-top-skus' => {
            database => 'sales',            # a name in %ExternalDatabases
            labels   => 'period',
            series   => 'sku',
            value    => 'returns',
            rank     => 1,
            sql      => q{
                SELECT period, sku, returns
                  FROM returns
                 WHERE period BETWEEN TO_CHAR(CAST(? AS date), 'YYYY-MM')
                                  AND TO_CHAR(CAST(? AS date), 'YYYY-MM')
              ORDER BY period, returns DESC
            },
        },
    );

A dashboard component for each chart, e.g.
F<local/html/Elements/ExternalReturnsTopSkus>:

    <& /Elements/ExternalChartBox,
        Chart   => 'returns-top-skus',
        Title   => loc('Returns: top SKUs by month'),
        Type    => 'bar',
        Stacked => 1,
    &>

and its name added to C<$HomepageComponents>.

=head1 DESCRIPTION

Draws Chart.js charts of data from external databases on RT dashboards,
with Start and End date fields that redraw the chart.

=over

=item F</Helpers/ExternalChartData>

Runs a chart's query for a period and turns the rows into Chart.js data.
Returns JSON over HTTP (or, with C<Format=tsv>, the numbers as a TSV spreadsheet
download), or a Perl hashref when called as a component.

=item F</Elements/ExternalChartBox>

The dashboard box: title, date fields, filter dropdowns, a TSV download
button, the chart. It draws the first time
by calling the Helper as a component, and fetches the Helper's JSON when a
date changes.

=back

The database connections come from RT::Extension::ExternalDB.

=head1 CONFIGURATION

C<%ExternalCharts> maps a chart name (used in the URL and by the box's
C<Chart> argument) to its definition:

=over

=item title (optional)

The chart's title, one line of text (at most 200 characters): the box's
title unless its component passes C<Title>, and C<title> in the REST2 list.
Like filter labels, it goes through RT's localization (C<loc>).

=item notes (optional)

What the chart shows, for programs that use it through REST2 (an AI agent
through an MCP server, a script): what is measured and in what units,
which date the period applies to, what the series and any "other" are,
caveats such as a partial current month. Plain text, at most 2000
characters, shown as written; the box doesn't show it. It is sent to
every user who can see the chart.

=item database (required)

The name of the database in C<%ExternalDatabases>.

=item sql (required)

The query. It has two placeholders, bound to Start and End (in that
order) as C<YYYY-MM-DD>. Sort the rows in SQL: the order of the rows is
the order of the labels. With C<filters>, a C<{name}> marker for each
filter (see below).

=item labels (required)

The column holding the x-axis label (or pie slice name).

=item then one of

=over

=item values => [ { column => 'col', label => 'Legend' }, ... ]

One dataset per column. Rows with the same label are added up.

A column with C<< axis => 'right' >> is drawn against a second value
axis on the right of the chart, for a measure on a different scale (e.g.
shipments on the left, an error rate on the right). The default is
C<left>. The box's C<Axes> argument sets each axis's title and number
format.

A column can have C<< description => 'col' >>: the column holding hover
text for that column's points (see C<description> below for how it shows). Each column has its
own, so a row can explain each of its numbers separately:

    sql    => q{ SELECT period, shipments, shipments_note, errors, errors_note ... },
    values => [
        { column => 'shipments', label => 'Shipments', description => 'shipments_note' },
        { column => 'errors',    label => 'Errors',    description => 'errors_note' },
    ],

A column can also have C<< color => '#RRGGBB' >> (or C<#RRGGBBAA>), for
its line or bars and its legend entry, instead of the next colour of
RT's colour scheme ($JSChartColorScheme). Useful when the scheme's
first colours are close, like the default's two blues.

=item series => 'col', value => 'col'

One dataset per distinct value of the series column. Missing
label/series combinations become 0.

=item series => 'col', value => 'col', rank => 1

One dataset per rank: dataset 1 is each label's largest series value,
dataset 2 the next, and so on. Each segment carries its series name (shown
in the tooltip). For "top N per period" rows, where the names differ
between periods.

With C<rank>, C<< other => qr/.../ >> moves series values matching the
pattern into a last, grey dataset that isn't ranked. Its legend label and
tooltip name are C<other_label> if set (localized); otherwise both are
the matching row's series value, like any series value (the legend shows
the first matching row's). Without C<other_label> the pattern should
match one row per label with the same value in every label (the SQL
adding them up): if it matches several rows in a label (they are added
up) or different values, a warning is logged, once per chart per server
process. In a stacked chart it is drawn at the
bottom of every stack, whatever its size, and listed last in the legend,
where a click hides it like any dataset. Without C<other>, a row such
as "Other" from the SQL is ranked like any series value.

As a pie or doughnut (the box's C<Type>), rank and series data are a
ring per label (the first outermost), a wedge per rank or series value in
the same colour in every ring, the C<other> rows a grey wedge named after
C<other_label>; one ring for a single label. C<values> data is a ring per
column, a wedge per label.

A chart whose C<labels> and C<series> are the same column (one row per
SKU, say) has each label as its own series value, so it is drawn as the
values chart C<< values => [ { column => VALUE, description => DESCRIPTION } ] >>,
its C<other> and C<other_label> kept and C<rank> having no effect. A
warning is logged when RT starts, and the data carries one for the box
(L</Data>). Use C<values> instead.

=back

=item description (optional; with C<series>)

A column holding hover text for each row's segment, wedge or point,
shown in the tooltip under its name and value. (With C<values>, each
column names its own instead; see above.) For a SKU breakdown, e.g.

    sql         => q{ SELECT r.period, r.sku, s.name AS sku_name, SUM(r.returns) AS returns ... },
    series      => 'sku',
    value       => 'returns',
    rank        => 1,
    description => 'sku_name',

shows "Shiny Widgets" under "SKU12345: 41". The text goes with the row it
came from:

=over

=item with C<series> (ranked or not), each bar segment or point gets its
row's text, so every point of a line shows the text its rows carry

=item with C<values>, each column's point gets the row's text from that
column's own C<description> column

=item a pie or doughnut wedge gets the text of the row(s) for its label
(a pie of C<values>: C<< values => [ { column => 'returns', label => 'Returns', description => 'sku_name' } ] >>)

=back

Several rows added up into one segment show each different text once,
one per line. Blank or NULL text shows nothing. Rows matching C<other>
show none. Line breaks in the text start new tooltip lines, and long
lines wrap. The text is drawn on the canvas, never as HTML. Descriptions
aren't in the TSV download.

=item lines (optional)

Reference lines across the chart: a list of label => line pairs, drawn in
that order.

    lines => [
        'Monthly average' => { stat => 'mean', of => 'totals' },
        '90th percentile' => { stat => 'p90',  of => 'totals', color => '#0066CCB3' },
        'Overall average' => { sql  => q{ SELECT AVG(returns) FROM returns WHERE ... ? ... ? } },
        'Limit'           => 250,
    ],

A line is one of:

=over

=item a number, or C<< { value => 250 } >>

A fixed line.

=item C<< { stat => ..., of => ... } >>

Computed from the chart's own numbers, after the query. C<stat> is
C<mean>, C<median>, C<min>, C<max>, or a percentile C<p0> .. C<p100>
(e.g. C<p90>, C<p99.5>), computed by linear interpolation like
PostgreSQL's C<percentile_cont> and Excel's C<PERCENTILE.INC>. C<of> is

=over

=item C<totals>: each label's total (the height of each stacked bar)

=item C<values>: every number on the chart, leaving out the 0s the layouts
fill in for missing combinations (e.g. a rank a month doesn't have)

=item a dataset's label (e.g. C<#1>, or a C<values> column's label): that
dataset's numbers, without the filled-in 0s

=back

=item C<< { sql => q{ ... } } >>

A query returning one value, from the chart's database. If it has
placeholders, the first is bound to Start and the second to End (as
C<YYYY-MM-DD>), like the chart's query.

=back

Each can also have C<< axis => 'left' >> or C<'right'>: the value axis
the line is drawn against, with its tag on that side. The default is the
axis of the dataset a C<stat> is C<of> (so a statistic of a right-axis
column is on the right), else C<left>.

Each can also have C<color>: a hex colour, C<#RRGGBB> or C<#RRGGBBAA>
(with opacity), for the line, its value tag and its legend entry.
Default C<#FF0000B3> (red, 70% opaque). And C<< hidden => 1 >>: the line
starts switched off (see below).

Each line is in the chart's legend, under its label, and its value is in
an arrow tag on the value axis, in the line's colour and opacity (scale
numbers the tag would cover are left out). Clicking the legend entry
hides or shows the line.

A line with no value (no numbers, NULL, the query failed) isn't drawn;
a failed query is logged. Drawn by chartjs-plugin-annotation, on bar and
line charts.

=item filters (optional)

Dropdowns that change the query: a list of name => filter pairs. Each
option is a piece of SQL from this definition, put in place of
C<{name}> in C<sql> (and in C<sql> lines), in brackets. The browser
only ever sends an option's key.

    filters => [
        division => {
            label   => 'Division',
            default => 'all',              # default: the first option
            options => [
                all  => { label => 'All divisions', sql => '1=1' },
                div1 => { label => 'Division 1',
                          sql   => q{productline IN ('Widgets', 'Gadgets')} },
                div2 => { label => 'Division 2',
                          sql   => q{productline IN ('Sprockets', 'Cogs')} },
            ],
        },
    ],
    sql => q{ SELECT ... WHERE period BETWEEN ? AND ? AND {division} ... },

Filter names are letters, digits and C<_>, and not C<Chart>, C<Start>
or C<End>; option keys are letters, digits, C<_>, C<-> and C<.>. Every
C<{word}> in the SQL must be a filter, and every filter must be used.
To share a filter between charts, put it in a variable in the config
file.

The Helper takes the choice as a parameter named after the filter
(C<division=div1>); an unknown key is an error (400). The box shows a
dropdown per filter; its C<Filters> and C<ShowFilters> arguments set the
starting choice and hide or fix it.

=item allow (optional)

C<< sub { my ($user) = @_; ... } >>: who may see the chart. Without it,
any RT user. For RT groups:

    allow => sub { RT::Extension::ExternalChart->InGroup( $_[0], 'Finance' ) },

=item cache (optional)

Seconds to keep a result, per chart, period and filter choice, in each
RT server process.

=back

The definitions are checked when RT starts; problems are logged, and a
chart with a problem returns an error instead of running.

=head1 METHODS

=head2 Chart NAME

Returns NAME's definition and, if it has a problem, a description of the
problem; or nothing if there is no such chart.

=cut

sub Chart {
    my ( $class, $name ) = @_;
    my $all = RT->Config->Get('ExternalCharts');
    return unless ref $all eq 'HASH' && defined $name && exists $all->{$name};
    my $def = $all->{$name};
    return ( $def, _Problem($def) );
}

=head2 Names

The configured chart names.

=cut

sub Names {
    my $all = RT->Config->Get('ExternalCharts');
    return ref $all eq 'HASH' ? sort keys %$all : ();
}

=head2 InGroup USER, GROUP

True if USER (an RT::User) is a member of the user-defined group GROUP,
directly or through other groups. For C<allow>.

=cut

sub InGroup {
    my ( $class, $user, $name ) = @_;
    return 0 unless $user && $user->id;
    my $group = RT::Group->new( RT->SystemUser );
    $group->LoadUserDefinedGroup($name);
    return $group->id && $group->HasMemberRecursively( $user->PrincipalObj ) ? 1 : 0;
}

=head2 Lines DEFINITION

A chart definition's C<lines> as a list of hashrefs, in order:
C<< { label, color, value } >>, C<< { label, color, stat, of } >> or
C<< { label, color, sql } >> (each maybe with C<hidden>), with C<color>
filled in.

=cut

our $DEFAULT_LINE_COLOR = '#FF0000B3';

sub Lines {
    my ( $class, $def ) = @_;
    my @pairs = @{ $def->{lines} || [] };
    my @lines;
    while ( my ( $label, $spec ) = splice @pairs, 0, 2 ) {
        my %line = ref $spec eq 'HASH' ? %$spec : ( value => $spec );
        $line{label} = $label;
        $line{color} //= $DEFAULT_LINE_COLOR;
        $line{axis}  //= $class->Axis( $def, $line{of} );
        push @lines, \%line;
    }
    return @lines;
}

=head2 Axis DEFINITION, LABEL

The value axis (C<left> or C<right>) of the C<values> column with this
legend label; C<left> for anything else.

=cut

sub Axis {
    my ( $class, $def, $label ) = @_;
    return 'left' unless defined $label && ref $def->{values} eq 'ARRAY';
    my ($column) = grep { ref $_ eq 'HASH' && ( $_->{label} // $_->{column} // '' ) eq $label } @{ $def->{values} };
    return $column && ( $column->{axis} // '' ) eq 'right' ? 'right' : 'left';
}

=head2 Filters DEFINITION

A chart definition's C<filters> as a list of hashrefs, in order:
C<< { name, label, default, options => [ { key, label, sql }, ... ] } >>,
with C<label> and C<default> filled in.

=cut

sub Filters {
    my ( $class, $def ) = @_;
    my @pairs = @{ $def->{filters} || [] };
    my @filters;
    while ( my ( $name, $spec ) = splice @pairs, 0, 2 ) {
        my @opts = @{ $spec->{options} || [] };
        my @options;
        while ( my ( $key, $opt ) = splice @opts, 0, 2 ) {
            push @options, { key => $key, label => $opt->{label}, sql => $opt->{sql} };
        }
        push @filters, {
            name    => $name,
            label   => $spec->{label} // $name,
            default => $spec->{default} // ( @options ? $options[0]{key} : undef ),
            options => \@options,
        };
    }
    return @filters;
}

=head2 FillSQL SQL, FRAGMENTS

SQL with each C<{name}> replaced by C<(FRAGMENTS-E<gt>{name})>. Markers
without a fragment are left as they are.

=cut

my $MARKER = qr/\{([A-Za-z_]\w*)\}/;

sub FillSQL {
    my ( $class, $sql, $fragments ) = @_;
    $sql =~ s/$MARKER/exists $fragments->{$1} ? "($fragments->{$1})" : "{$1}"/ge;
    return $sql;
}

=head2 Statistic STAT, NUMBERS

C<mean>, C<median>, C<min>, C<max> or C<pNN> of NUMBERS; undef if there
are none. Percentiles are linearly interpolated between the two nearest
values (like PostgreSQL's C<percentile_cont>).

=cut

sub Statistic {
    my ( $class, $stat, @x ) = @_;
    return undef unless @x;
    return List::Util::sum(@x) / @x if $stat eq 'mean';
    return List::Util::min(@x) if $stat eq 'min';
    return List::Util::max(@x) if $stat eq 'max';
    my ($p) = $stat eq 'median' ? (50) : $stat =~ /^p(\d+(?:\.\d+)?)$/ or return undef;
    @x = sort { $a <=> $b } @x;
    my $pos  = $#x * $p / 100;
    my $low  = int $pos;
    my $high = $low < $#x ? $low + 1 : $low;
    return $x[$low] + ( $x[$high] - $x[$low] ) * ( $pos - $low );
}

=head2 Data Chart => NAME, CurrentUser => USER [, Start => DATE, End => DATE, Filters => { NAME => KEY, ... }]

Runs chart NAME's query for a period, as CurrentUser (an
L<RT::CurrentUser>), and returns C<( STATUS, RESULT )>: an HTTP status code
and the result as a hashref. This is what F</Helpers/ExternalChartData>
returns, what the dashboard box draws, and what the REST2 endpoint
C</externalchart/NAME> sends.

Start and End: read with L<DateTime::Format::Natural> in the user's time
zone, slashes month first (C<2026-01-15>, C<01/15/2026>, C<yesterday>,
C<12 months ago>); not given (undef): the trailing year, today - 12 months
.. today. Filters: for each of the chart's filters, an option's key (not
given: the filter's default); other keys in the hash are ignored, so a
request's parameters can be passed as they are.

The result:

    {
      chart    => 'returns-top-skus',
      start    => '2025-11-14', end => '2026-11-14',   # the dates used
      filters  => { division => 'div1' },              # the choices used
      labels   => [ '2025-12', '2026-01', ... ],       # x axis
      layout   => 'rank',                              # rank, series or values
      other_index => 9,                                # values only: the "other" label's index
      warnings => [ '...' ],                           # about the definition, for the box
      datasets => [ { label => '#1', data => [ 77, 50, ... ], names => [ ... ],
                      descriptions => [ ... ], axis => 'right', color => '...' }, ...
                    { label => 'Other', data => [ ... ], names => [ ... ], other => 1 } ],
      lines    => [ { label => 'Monthly average', value => 197, color => '#FF0000B3',
                      hidden => 1, axis => 'right' }, ... ],
    }

C<names>, C<descriptions>, C<axis>, C<color>, C<other>, C<hidden>,
C<other_index> and C<warnings> only where they apply. C<layout> says what the datasets are: C<rank> (a
dataset per rank, C<names> the series values, and an C<other> dataset),
C<series> (a dataset per series value) or C<values> (a dataset per
values column, C<other_index> the label C<other> added up into).
C<warnings> (localized) say the definition was read another way, e.g.
C<labels> and C<series> the same column, or C<other> with C<values>; the
box shows them above the chart, with a button that hides them for the
rest of the page view. On an error, the status says which (404 unknown chart,
403 C<allow> said no, 400 bad dates or filter choice, 500 the chart's
definition has a problem, 502 the query failed; the last two are logged)
and the result is C<< { error => MESSAGE, start, end, filters } >>.

Results are cached as the chart's C<cache> says, per server process.

=cut

sub Data {
    my ( $class, %args ) = @_;
    my ( $code, $result ) = $class->_Data(%args);
    return ( $code, _Public($result) );
}

=head2 TSV (same arguments as L</Data>)

The chart's numbers as a tab-separated table, the way RT's own
spreadsheet export writes it (with a UTF-8 byte order mark): returns
C<( STATUS, TEXT, FILENAME )>; on an error, C<( STATUS, MESSAGE )>. One
row per label; columns: the label column, then each dataset's numbers
(after a column of segment names, where it has names), as the database
returned them; a missing combination is an empty cell. Reference lines
and descriptions are left out.

=cut

sub TSV {
    my ( $class, %args ) = @_;
    my ( $code, $result, $def ) = $class->_Data(%args);
    return ( $code, $result->{error} ) if $code != 200;
    my $chosen = $result->{filters} || {};
    my $name = join '_', $result->{chart}, ( map { $chosen->{$_} } sort keys %$chosen ), $result->{start}, $result->{end};
    $name =~ s/[^\w.-]+/-/g;
    return ( 200, "\x{FEFF}" . _ToTSV( $def, $result ), "$name.tsv" );
}

# ---------------------------------------------------------------------------
# Data: the query, the rows -> Chart.js data, the reference lines.

my %CACHE;    # "chart\0start\0end\0filter choices" => [ expires, result ]

# ( STATUS, RESULT with the internal _present and _raw, the definition )
sub _Data {
    my ( $class, %args ) = @_;
    my $cu    = $args{CurrentUser} or die "RT::Extension::ExternalChart->Data needs a CurrentUser\n";
    my $Chart = $args{Chart} // '';
    my $loc   = sub { $cu->loc(@_) };

    # The user's time zone (their preference, else $Timezone, else UTC) and
    # today there. Defaults: the trailing year; from 29 February, a year back
    # is 28 February.
    my $tz    = RT::Date->new($cu)->Timezone('user');
    my $today = DateTime->today( time_zone => $tz );
    my $Start = $args{Start} // $today->clone->subtract( years => 1, end_of_month => 'limit' )->ymd;
    my $End   = $args{End}   // $today->ymd;

    my ( $start, $start_error ) = _ParseDate( $Start, $tz );
    my ( $end,   $end_error )   = _ParseDate( $End,   $tz );

    # Echoed in every result, errors included: the dates used, as
    # YYYY-MM-DD, or what was given if it couldn't be read.
    my %period = ( start => $start ? $start->ymd : "$Start", end => $end ? $end->ymd : "$End" );

    my ( $def, $problem ) = $class->Chart($Chart);

    # Filters: each one's chosen key (the request's, else the default) and
    # the SQL of that option. Echoed in every result as "filters".
    my $given = ref $args{Filters} eq 'HASH' ? $args{Filters} : {};
    my ( %chosen, %fragment, $filter_error );
    for my $f ( $def && !$problem ? $class->Filters($def) : () ) {
        my $key = $given->{ $f->{name} };
        $key = join ', ', @$key if ref $key eq 'ARRAY';    # given twice: not an option
        $key = $f->{default} unless defined $key && length $key;
        my ($option) = grep { $_->{key} eq $key } @{ $f->{options} };
        $chosen{ $f->{name} } = "$key";
        if ($option) {
            $fragment{ $f->{name} } = $option->{sql};
        }
        else {
            $filter_error //= $loc->( '[_1]: "[_2]" is not one of the choices.', $loc->( $f->{label} ), "$key" );
        }
    }
    $period{filters} = \%chosen;

    if ( !$def ) {
        return ( 404, { error => $loc->( 'Unknown chart: [_1]', $Chart ), %period } );
    }
    if ($problem) {
        RT->Logger->error("External chart '$Chart': $problem");
        return ( 500, { error => $loc->( 'The chart [_1] is not set up correctly.', $Chart ), %period } );
    }
    if ( $def->{allow} && !$def->{allow}->( $cu->UserObj ) ) {
        return ( 403, { error => $loc->('Permission Denied'), %period } );
    }
    if ( !$start || !$end ) {
        my ( $name, $value, $why ) = $start ? ( $loc->('End'), $End, $end_error ) : ( $loc->('Start'), $Start, $start_error );
        RT->Logger->debug("ExternalChartData $Chart: $name: $why");
        return ( 400, { error => $loc->( '[_1]: "[_2]" is not a date.', $name, $value ), %period } );
    }
    if ( $start > $end ) {
        return ( 400, { error => $loc->('Start must not be after End.'), %period } );
    }
    if ($filter_error) {
        return ( 400, { error => $filter_error, %period } );
    }

    my $key = join "\0", $Chart, $period{start}, $period{end}, map {"$_=$chosen{$_}"} sort keys %chosen;
    if ( $def->{cache} && $CACHE{$key} && $CACHE{$key}[0] > time ) {
        return ( 200, $CACHE{$key}[1], ( _AsValues($def) )[0] );
    }

    # The connection is managed by RT::Extension::ExternalDB: one per server
    # process, checked once per request, reopened if dropped.
    my $dbh  = eval { RT::Extension::ExternalDB->dbh( $def->{database} ) };
    my $sql  = $class->FillSQL( $def->{sql}, \%fragment );
    my $rows = $dbh && eval { $dbh->selectall_arrayref( $sql, { Slice => {} }, $period{start}, $period{end} ) };
    unless ( ref $rows eq 'ARRAY' ) {
        RT->Logger->error( "ExternalChartData $Chart: " . ( $@ || 'no rows returned' ) );
        return ( 502, { error => $loc->('Could not load the chart data.'), %period } );
    }
    my ($drawn) = _AsValues($def);
    my $result = { chart => $Chart, %period, %{ _ToChart( $drawn, $rows, $loc, $Chart ) } };
    $result->{lines} = _ToLines( $drawn, $result, $dbh, \%fragment, $loc, $period{start}, $period{end} );
    my @warnings = map { my ( undef, $text, @args ) = @$_; $loc->( $text, @args ) } _Warnings($def);
    $result->{warnings} = \@warnings if @warnings;
    $CACHE{$key} = [ time + $def->{cache}, $result ] if $def->{cache};
    return ( 200, $result, $drawn );
}

# Start/End -> ( DateTime (the day) ), or ( undef, the parser's error ).
# Relative dates ("yesterday") are relative to the user's today. Dates with
# slashes are month first (US): 01/02/2026 is 2 January.
sub _ParseDate {
    my ( $value, $tz ) = @_;
    require DateTime::Format::Natural;
    my $parser = DateTime::Format::Natural->new( time_zone => $tz, format => 'm/d/y' );
    my $dt     = $parser->parse_datetime( $value // '' );
    return $parser->success ? ( $dt->truncate( to => 'day' ) ) : ( undef, $parser->error );
}

# Rows (arrayref of hashrefs) -> { labels, datasets }. Each dataset also
# gets, for each label:
#   _present  whether the number came from the rows (1) or is a 0 filled in
#             for a missing combination (0). Used by the lines and the TSV.
#   _raw      the number as the database returned it (e.g. "12.50"; undef
#             for NULL), or the sum when several rows were added up. For
#             the TSV.
# Both are removed before the result goes out (_Public).

# A cell several rows may add up to: [ sum, raw value, rows, descriptions ].
# The descriptions are the rows' "description" column values, each
# different non-blank one once, in row order.
sub _Add {
    my ( $cell, $v, $d ) = @_;
    $cell->[0] += $v // 0;
    $cell->[1] = $v;
    $cell->[2]++;
    push @{ $cell->[3] }, $d if defined $d && $d =~ /\S/ && !grep { $_ eq $d } @{ $cell->[3] || [] };
}
sub _Raw { my ($cell) = @_; $cell ? ( $cell->[2] == 1 ? $cell->[1] : $cell->[0] ) : undef }
# A cell's description: its descriptions one per line, '' if none.
sub _Described { my ($cell) = @_; join "\n", @{ ( $cell && $cell->[3] ) || [] } }

my %OTHER_WARNED;    # chart => 1: its "other" warning is logged once per process

sub _ToChart {
    my ( $def, $rows, $loc, $chart ) = @_;
    my $label_col = $def->{labels};
    my $desc_col  = $def->{description};
    # The row's description, if the chart has a description column.
    my $desc_of = sub { defined $desc_col ? $_[0]->{$desc_col} : undef };

    my ( @labels, %seen_label );
    for my $row (@$rows) {
        my $l = $row->{$label_col} // '';
        push @labels, $l unless $seen_label{$l}++;
    }

    my ( @datasets, $other_index );
    if ( $def->{series} && $def->{rank} ) {
        # Per label: the series values largest first, and the "other" rows.
        my ( %ranked, %other, %other_names );
        for my $row (@$rows) {
            my $l = $row->{$label_col} // '';
            my $s = $row->{ $def->{series} } // '';
            my $v = $row->{ $def->{value} };
            if ( $def->{other} && $s =~ $def->{other} ) {
                _Add( $other{$l} ||= [], $v );
                push @{ $other_names{$l} }, "$s";
            }
            else {
                push @{ $ranked{$l} }, [ $s, $v, $desc_of->($row) ];
            }
        }
        my $depth = 0;
        for my $l (@labels) {
            my $list = $ranked{$l} ||= [];
            @$list = sort { ( $b->[1] // 0 ) <=> ( $a->[1] // 0 ) } @$list;    # stable: ties keep row order
            $depth = @$list if @$list > $depth;
        }
        for my $i ( 0 .. $depth - 1 ) {
            push @datasets, {
                label    => $loc->( '#[_1]', $i + 1 ),
                data     => [ map { 0 + ( $ranked{$_}[$i] ? $ranked{$_}[$i][1] // 0 : 0 ) } @labels ],
                names    => [ map { $ranked{$_}[$i] ? "$ranked{$_}[$i][0]" : '' } @labels ],
                _present => [ map { $ranked{$_}[$i] ? 1 : 0 } @labels ],
                _raw     => [ map { $ranked{$_}[$i] ? $ranked{$_}[$i][1] : undef } @labels ],
                ( defined $desc_col
                  ? ( descriptions => [ map {
                        my $d = $ranked{$_}[$i] ? $ranked{$_}[$i][2] : undef;
                        defined $d && $d =~ /\S/ ? "$d" : '' } @labels ] )
                  : () ),
            };
        }
        if (%other) {
            # Its name: other_label, else the first matching row's series
            # value, as for any series value. Its segments' names (the
            # tooltip): other_label, else each label's first matching row's.
            my @with = grep { $other{$_} } @labels;
            my $own  = defined $def->{other_label} ? $loc->( $def->{other_label} ) : undef;
            unless ( defined $own ) {
                # Without other_label, one name should cover them all: one
                # row per label (the SQL adding them up), the same value in
                # every label.
                my @several = grep { @{ $other_names{$_} } > 1 } @with;
                my %values  = map { map { $_ => 1 } @{ $other_names{$_} } } @with;
                if ( ( @several || keys %values > 1 ) && !$OTHER_WARNED{ $chart // '' }++ ) {
                    RT->Logger->warning(
                        "External chart '" . ( $chart // '' ) . "': 'other' matches "
                        . ( @several
                            ? "several rows in one label ($several[0]: " . join( ', ', @{ $other_names{ $several[0] } } ) . '), added up'
                            : 'different values (' . join( ', ', sort keys %values ) . ')' )
                        . ", shown as '$other_names{ $with[0] }[0]'. Set other_label, or have the SQL return one row per label." );
                }
            }
            my $label = $own // $other_names{ $with[0] }[0];
            $label = $loc->('Other') unless length $label;
            push @datasets, {
                label => "$label",
                data  => [ map { 0 + ( $other{$_} ? $other{$_}[0] : 0 ) } @labels ],
                names => [ map { !$other{$_} ? '' : $own // "$other_names{$_}[0]" } @labels ],
                other => \1,
                _present => [ map { exists $other{$_} ? 1 : 0 } @labels ],
                _raw     => [ map { _Raw( $other{$_} ) } @labels ],
            };
        }
    }
    elsif ( my $series = $def->{series} ) {
        my ( @names, %seen, %sum );
        for my $row (@$rows) {
            my $s = $row->{$series} // '';
            push @names, $s unless $seen{$s}++;
            _Add( $sum{$s}{ $row->{$label_col} // '' } ||= [], $row->{ $def->{value} }, $desc_of->($row) );
        }
        @datasets = map {
            my $s = $_;
            {
                label    => "$s",
                data     => [ map { 0 + ( $sum{$s}{$_} ? $sum{$s}{$_}[0] : 0 ) } @labels ],
                _present => [ map { exists $sum{$s}{$_} ? 1 : 0 } @labels ],
                _raw     => [ map { _Raw( $sum{$s}{$_} ) } @labels ],
                ( defined $desc_col ? ( descriptions => [ map { _Described( $sum{$s}{$_} ) } @labels ] ) : () ),
            }
        } @names;
    }
    else {
        # Labels matching "other" are added up into one label, last, with
        # no description (as a ranked chart's "other").
        my ( %sum, @other_names );
        my $OTHER = "\0other";
        for my $row (@$rows) {
            my $l = $row->{$label_col} // '';
            my $is_other = $def->{other} && $l =~ $def->{other};
            if ($is_other) {
                push @other_names, "$l" unless grep { $_ eq $l } @other_names;
                $l = $OTHER;
            }
            # Each column's text from its own paired column (its "description").
            for my $v ( @{ $def->{values} } ) {
                _Add( $sum{$l}{ $v->{column} } ||= [], $row->{ $v->{column} },
                      !$is_other && defined $v->{description} ? $row->{ $v->{description} } : undef );
            }
        }
        if (@other_names) {
            my $own = defined $def->{other_label} ? $loc->( $def->{other_label} ) : undef;
            if ( !defined $own && @other_names > 1 && !$OTHER_WARNED{ $chart // '' }++ ) {
                RT->Logger->warning( "External chart '" . ( $chart // '' ) . "': 'other' matches different labels ("
                    . join( ', ', @other_names ) . "), added up, shown as '$other_names[0]'. Set other_label." );
            }
            my $name = $own // $other_names[0];
            $name = $loc->('Other') unless length $name;
            my %is = map { $_ => 1 } @other_names;
            @labels = ( ( grep { !$is{$_} && $_ ne $name } @labels ), $name );
            my $cells = delete $sum{$OTHER};
            # A label of its own with other's name: added in.
            if ( my $same = !$is{$name} && delete $sum{$name} ) {
                for my $col ( keys %$same ) {
                    my $c = $cells->{$col} ||= [];
                    $c->[0] += $same->{$col}[0] // 0;
                    $c->[2] += $same->{$col}[2];
                }
            }
            $sum{$name} = $cells;
            $other_index = $#labels;
        }
        @datasets = map {
            my $v = $_;
            {
                label    => "$v->{label}",
                data     => [ map { 0 + $sum{$_}{ $v->{column} }[0] } @labels ],
                _present => [ map {1} @labels ],
                _raw     => [ map { _Raw( $sum{$_}{ $v->{column} } ) } @labels ],
                ( defined $v->{description} ? ( descriptions => [ map { _Described( $sum{$_}{ $v->{column} } ) } @labels ] ) : () ),
                ( ( $v->{axis} // '' ) eq 'right' ? ( axis => 'right' ) : () ),
                ( defined $v->{color} ? ( color => "$v->{color}" ) : () ),
            }
        } @{ $def->{values} };
    }

    # "$_" / 0 + ...: labels go out as JSON strings and data as numbers
    # (DBI returns numbers as strings).
    # How the datasets are laid out, for a reader (a pie draws rank and
    # series data a ring per label, values data a ring per column).
    my $layout = $def->{series} ? ( $def->{rank} ? 'rank' : 'series' ) : 'values';
    return { labels => [ map {"$_"} @labels ], datasets => \@datasets, layout => $layout,
             ( defined $other_index ? ( other_index => $other_index ) : () ) };
}

# A definition whose labels and series are the same column is a values
# chart: each label is its own series value, so a dataset per series value
# (or per rank: every SKU is its label's #1) is one column of numbers.
# Returns the definition to draw with (the same one if nothing changes) and
# a warning for the log, or nothing.
sub _AsValues {
    my ($def) = @_;
    return ($def) unless ref $def eq 'HASH' && defined $def->{series} && defined $def->{labels}
        && $def->{series} eq $def->{labels};
    my %as = %$def;
    my $value = delete $as{value};
    my $desc  = delete $as{description};
    delete @as{qw(series rank)};
    my $column = { column => $value, label => $value, ( defined $desc ? ( description => $desc ) : () ) };
    $as{values} = [$column];
    my $shown = "values => [ { column => '$value'" . ( defined $desc ? ", description => '$desc'" : '' ) . ' } ]';
    my @replaced = ( 'series', 'value', ( $def->{rank} ? 'rank' : () ), ( defined $desc ? 'description' : () ) );
    my $replaced = join( ', ', @replaced[ 0 .. $#replaced - 1 ] ) . " and $replaced[-1]";
    return ( \%as, "'labels' and 'series' are the same column ('$def->{labels}'), so each label is its own series value: "
        . "drawn as a values chart, as $shown would be" . ( $def->{rank} ? " ('rank' has no effect)" : '' )
        . ". Use that instead of $replaced." );
}

# The definition's warnings: [ for the log, for the box (to localize), its
# arguments ], from the definition as written. Logged when RT starts; the
# box's go out with the data.
sub _Warnings {
    my ($def) = @_;
    my ( $drawn, $same ) = _AsValues($def);
    my @warnings;
    push @warnings, [ $same, 'This chart\'s labels and series are the same column ([_1]), so it is drawn as a values chart. Its definition should use values instead.', $def->{labels} ]
        if $same;
    push @warnings, [ "'other' with 'values' adds up the labels it matches into one label, last; this may lead to unexpected behaviour "
            . "(reference lines and statistics count them as one label, and a label the pattern matches by mistake is hidden in it).",
        'This chart adds up the labels its "other" setting matches into one, which may lead to unexpected results.' ]
        if ref $drawn eq 'HASH' && defined $drawn->{values} && $drawn->{other};
    return @warnings;
}

# The chart's reference lines -> [ { label, value, color }, ... ], in the
# order configured. Lines without a value are left out.
sub _ToLines {
    my ( $def, $chart, $dbh, $fragments, $loc, @period ) = @_;
    my ( $labels, $datasets ) = @{$chart}{qw(labels datasets)};

    # The numbers a statistic is taken over.
    my $numbers = sub {
        my ($of) = @_;
        if ( $of eq 'totals' ) {
            return map { my $i = $_; List::Util::sum0( map { $_->{data}[$i] } @$datasets ) } 0 .. $#$labels;
        }
        my @sets = $of eq 'values' ? @$datasets : grep { $_->{label} eq $of } @$datasets;
        RT->Logger->warning("External chart '$chart->{chart}': lines: no dataset labelled '$of'")
            unless @sets || $of eq 'values';
        return map {
            my $ds = $_;
            map { $ds->{_present}[$_] ? $ds->{data}[$_] : () } 0 .. $#$labels
        } @sets;
    };

    my @lines;
    for my $line ( __PACKAGE__->Lines($def) ) {
        my $value;
        if ( defined $line->{value} ) {
            $value = $line->{value};
        }
        elsif ( defined $line->{stat} ) {
            $value = __PACKAGE__->Statistic( $line->{stat}, $numbers->( $line->{of} ) );
        }
        else {
            # Bind Start and End to as many placeholders as the query has.
            $value = eval {
                my $sth = $dbh->prepare( __PACKAGE__->FillSQL( $line->{sql}, $fragments ) );
                $sth->execute( @period[ 0 .. $sth->{NUM_OF_PARAMS} - 1 ] );
                my ($v) = $sth->fetchrow_array;
                $sth->finish;
                $v;
            };
            RT->Logger->error("External chart '$chart->{chart}': line '$line->{label}': $@") if $@;
        }
        next unless defined $value && Scalar::Util::looks_like_number($value);
        push @lines, { label => $loc->( $line->{label} ), value => 0 + $value, color => $line->{color},
                       ( $line->{hidden} ? ( hidden => \1 ) : () ),
                       ( $line->{axis} eq 'right' ? ( axis => 'right' ) : () ) };
    }
    return \@lines;
}

# TSV, the way RT's own export (/Elements/TSVExport) writes it: tabs
# between fields, no quoting, tabs in a value as four spaces, line breaks
# as a space, and a space in front of text starting with - + = @ " so a
# spreadsheet takes it as text, not a formula. Numbers are left alone (a
# negative number stays a number).
sub _TSVField {
    my ($v) = @_;
    return '' unless defined $v;
    return $v if Scalar::Util::looks_like_number($v) && $v !~ /^\s|\s$/;
    $v =~ s/(?:\n|\r)+/ /g;
    $v =~ s/\t/    /g;
    $v =~ s/^(?=-|\+|=|\@|")/ /;
    return $v;
}
sub _TSVRow { join( "\t", map { _TSVField($_) } @_ ) . "\n" }

# The result (with _present and _raw) -> TSV text.
sub _ToTSV {
    my ( $def, $result ) = @_;
    my ( $labels, $datasets ) = @{$result}{qw(labels datasets)};
    my @columns = ( [ $def->{labels}, $labels ] );
    for my $ds (@$datasets) {
        my $present = $ds->{_present};
        push @columns, [ "$ds->{label} " . ( $def->{series} // '' ),
                         [ map { $present->[$_] ? $ds->{names}[$_] : undef } 0 .. $#$labels ] ]
            if $ds->{names} && !$ds->{other};
        push @columns, [ $ds->{label}, [ map { $present->[$_] ? $ds->{_raw}[$_] : undef } 0 .. $#$labels ] ];
    }
    my $tsv = _TSVRow( map { $_->[0] } @columns );
    for my $i ( 0 .. $#$labels ) {
        $tsv .= _TSVRow( map { $_->[1][$i] } @columns );
    }
    return $tsv;
}

# The result without the internal _present and _raw: what goes out as JSON
# or to the box.
sub _Public {
    my ($result) = @_;
    return $result unless $result->{datasets};
    return { %$result, datasets => [ map { my %d = %$_; delete @d{qw(_present _raw)}; \%d } @{ $result->{datasets} } ] };
}

# A line's problem, or ''.
sub _LineProblem {
    my ($line) = @_;
    my $name = "line '$line->{label}'";
    my @kinds = grep { defined $line->{$_} } qw(value stat sql);
    return "$name needs one of a number, 'stat' or 'sql'" unless @kinds == 1;
    for my $key ( sort keys %$line ) {
        return "$name: unknown setting '$key'" unless $key =~ /^(?:label|color|hidden|value|stat|of|sql|axis)$/;
    }
    return "$name: '$line->{value}' is not a number"
        if defined $line->{value} && !Scalar::Util::looks_like_number( $line->{value} );
    if ( defined $line->{stat} ) {
        my ($p) = $line->{stat} =~ /^p(\d+(?:\.\d+)?)$/;
        return "$name: 'stat' must be mean, median, min, max or p0 .. p100"
            unless $line->{stat} =~ /^(?:mean|median|min|max)$/ || ( defined $p && $p <= 100 );
        return "$name: 'stat' needs 'of' (totals, values, or a dataset's label)"
            unless defined $line->{of} && length $line->{of};
    }
    return "$name: 'of' is only for 'stat'" if defined $line->{of} && !defined $line->{stat};
    return "$name: 'sql' is empty" if defined $line->{sql} && $line->{sql} !~ /\S/;
    return "$name: 'axis' must be left or right" if $line->{axis} !~ /^(?:left|right)$/;
    return "$name: 'hidden' must be 0 or 1" if defined $line->{hidden} && $line->{hidden} !~ /^[01]$/;
    return "$name: 'color' must be #RRGGBB or #RRGGBBAA"
        unless $line->{color} =~ /^#(?:[0-9a-f]{6}|[0-9a-f]{8})$/i;
    return '';
}

# A definition's first problem, or '' if none.
my %KNOWN = map { $_ => 1 } qw(title notes database sql labels values series value rank other other_label description lines filters allow cache);

# The filters' problem, or ''. Checked after the lines, so the lines' SQL
# can be searched for markers.
sub _FiltersProblem {
    my ($def) = @_;
    my @sql = ( $def->{sql}, map { $_->{sql} // () } __PACKAGE__->Lines($def) );
    my %used = map { $_ => 1 } map { /$MARKER/g } @sql;
    my %filter;
    if ( defined $def->{filters} ) {
        return "'filters' must be a list of name => { ... } pairs"
            unless ref $def->{filters} eq 'ARRAY' && @{ $def->{filters} } % 2 == 0;
        my @pairs = @{ $def->{filters} };
        while ( my ( $name, $spec ) = splice @pairs, 0, 2 ) {
            return "'filters': a filter's name must be letters, digits and _ (got '" . ( $name // '' ) . "')"
                unless defined $name && !ref $name && $name =~ /^[A-Za-z_]\w*$/;
            return "filter '$name': the name is used by the chart itself (Chart, Start, End)"
                if $name =~ /^(?:chart|start|end)$/i;
            return "filter '$name' is listed twice" if $filter{$name}++;
            return "filter '$name' must be a hash" unless ref $spec eq 'HASH';
            for my $key ( sort keys %$spec ) {
                return "filter '$name': unknown setting '$key'" unless $key =~ /^(?:label|default|options)$/;
            }
            return "filter '$name': 'label' must be text" if ref $spec->{label};
            return "filter '$name': 'options' must be a list of key => { label => ..., sql => ... } pairs"
                unless ref $spec->{options} eq 'ARRAY' && @{ $spec->{options} } && @{ $spec->{options} } % 2 == 0;
            my ( @opts, %key ) = @{ $spec->{options} };
            while ( my ( $key, $opt ) = splice @opts, 0, 2 ) {
                return "filter '$name': an option's key must be letters, digits, _, - and . (got '" . ( $key // '' ) . "')"
                    unless defined $key && !ref $key && $key =~ /^[\w.-]+$/;
                return "filter '$name': option '$key' is listed twice" if $key{$key}++;
                return "filter '$name': option '$key' must be { label => ..., sql => ... }" unless ref $opt eq 'HASH';
                for my $k ( sort keys %$opt ) {
                    return "filter '$name': option '$key': unknown setting '$k'" unless $k =~ /^(?:label|sql)$/;
                }
                return "filter '$name': option '$key' needs a 'label'"
                    unless defined $opt->{label} && !ref $opt->{label} && length $opt->{label};
                return "filter '$name': option '$key' needs 'sql'"
                    unless defined $opt->{sql} && !ref $opt->{sql} && $opt->{sql} =~ /\S/;
            }
            return "filter '$name': 'default' must be one of its options (" . join( ', ', sort keys %key ) . ")"
                if defined $spec->{default} && !$key{ $spec->{default} };
            return "filter '$name' isn't used: put {$name} in the SQL" unless $used{$name};
        }
    }
    for my $marker ( sort keys %used ) {
        return "the SQL has {$marker}, but there is no filter '$marker'" unless $filter{$marker};
    }
    return '';
}

sub _Problem {
    my ($def) = @_;
    return 'the definition must be a hash' unless ref $def eq 'HASH';
    for my $key (qw(database sql labels)) {
        return "no '$key'" unless defined $def->{$key} && length $def->{$key};
    }
    return "'title' must be one line of text, at most 200 characters"
        if defined $def->{title} && ( ref $def->{title} || !length $def->{title} || $def->{title} =~ /[\r\n]/ || length $def->{title} > 200 );
    return "'notes' must be text, at most 2000 characters"
        if defined $def->{notes} && ( ref $def->{notes} || length $def->{notes} > 2000 );
    my $databases = RT->Config->Get('ExternalDatabases');
    return "no database named '$def->{database}' in %ExternalDatabases"
        unless ref $databases eq 'HASH' && $databases->{ $def->{database} };

    if ( defined $def->{values} ) {
        return "'values' must be a list of { column => ..., label => ... }"
            unless ref $def->{values} eq 'ARRAY' && @{ $def->{values} }
            && !grep { ref $_ ne 'HASH' || !defined $_->{column} } @{ $def->{values} };
        return "'values' and 'series' can't be used together" if defined $def->{series};
        for my $v ( @{ $def->{values} } ) {
            return "'values': column '$v->{column}': 'axis' must be left or right"
                if defined $v->{axis} && $v->{axis} !~ /^(?:left|right)$/;
            return "'values': column '$v->{column}': 'color' must be #RRGGBB or #RRGGBBAA"
                if defined $v->{color} && $v->{color} !~ /^#(?:[0-9a-f]{6}|[0-9a-f]{8})$/i;
            return "'values': column '$v->{column}': 'description' must be a column name"
                if defined $v->{description} && ( ref $v->{description} || !length $v->{description} );
        }
        return "with 'values', put 'description' on each column: values => [ { column => ..., description => '...' } ]"
            if defined $def->{description};
    }
    elsif ( defined $def->{series} ) {
        return "'series' needs 'value'" unless defined $def->{value};
    }
    else {
        return "needs 'values', or 'series' and 'value'";
    }
    return "'rank' needs 'series'"  if $def->{rank}  && !defined $def->{series};
    return "'other' needs 'rank' and 'series'" if $def->{other} && !$def->{rank} && !defined $def->{values};
    return "'other' must be a qr// pattern" if defined $def->{other} && ref $def->{other} ne 'Regexp';
    return "'description' must be a column name"
        if defined $def->{description} && ( ref $def->{description} || !length $def->{description} );
    if ( defined $def->{lines} ) {
        return "'lines' must be a list of label => line pairs"
            unless ref $def->{lines} eq 'ARRAY' && @{ $def->{lines} } % 2 == 0;
        for my $i ( grep { $_ % 2 == 0 } 0 .. $#{ $def->{lines} } ) {
            my ( $label, $spec ) = @{ $def->{lines} }[ $i, $i + 1 ];
            return "'lines': each label must be text (got " . ( ref $label || 'nothing' ) . ")"
                if ref $label || !defined $label || !length $label;
            return "line '$label' must be a number or a hash"
                if ref $spec && ref $spec ne 'HASH';
        }
        for my $line ( __PACKAGE__->Lines($def) ) {
            my $problem = _LineProblem($line);
            return $problem if $problem;
        }
    }
    my $filters = _FiltersProblem($def);
    return $filters if $filters;
    return "'allow' must be a sub" if defined $def->{allow} && ref $def->{allow} ne 'CODE';
    return "'cache' must be a number of seconds"
        if defined $def->{cache} && $def->{cache} !~ /^\d+$/;
    return '';
}

RT->Config->RegisterPluginConfig(
    Plugin  => 'ExternalChart',
    Content => [ { Name => 'ExternalCharts' } ],
    Meta    => {
        ExternalCharts => {
            Type          => 'HASH',
            Immutable     => 1,
            PostLoadCheck => sub {
                my $self  = shift;
                my $value = $self->Get('ExternalCharts');
                return unless defined $value;
                if ( ref $value ne 'HASH' ) {
                    RT->Logger->error('%ExternalCharts must be a hash of name => { ... }');
                    return;
                }
                RT->Logger->error('RT::Extension::ExternalChart needs RT::Extension::ExternalDB: add Plugin(\'RT::Extension::ExternalDB\')')
                    unless grep { $_ eq 'RT::Extension::ExternalDB' } @{ $self->Get('Plugins') || [] };

                for my $name ( sort keys %$value ) {
                    my $def = $value->{$name};
                    if ( my $problem = _Problem($def) ) {
                        RT->Logger->error("External chart '$name': $problem");
                        next;
                    }
                    for my $key ( sort keys %$def ) {
                        RT->Logger->warning("External chart '$name': unknown setting '$key'") unless $KNOWN{$key};
                    }
                    RT->Logger->warning("External chart '$name': $_->[0]") for _Warnings($def);
                }
            },
        },
    },
);

=head1 REST2

Two REST 2.0 endpoints, found by REST2 itself (L<RT::REST2::Resource::ExternalCharts>,
L<RT::REST2::Resource::ExternalChart>):

    GET /REST/2.0/externalcharts                   the charts the user may see: title, notes, filters
    GET /REST/2.0/externalchart/NAME?Start=...&End=...&<filter>=<key>
                                                   a chart's data: L</Data>'s status and result

Both run as the REST2 user and refuse unprivileged users (403), as RT's
F</Helpers/> do. See README.md.

=head1 AUTHOR

mikeg@bsd-box.net

=head1 LICENSE

GPL version 2.

=cut

1;
