package RT::Extension::ExternalChart;

use strict;
use warnings;

our $VERSION = '6.0.0';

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
pattern into a last, grey dataset that isn't ranked, labelled
C<other_label> (default "Other").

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
my %KNOWN = map { $_ => 1 } qw(database sql labels values series value rank other other_label description lines filters allow cache);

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
    return "'other' needs 'rank'"   if $def->{other} && !$def->{rank};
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
                }
            },
        },
    },
);

=head1 AUTHOR

mikeg@bsd-box.net

=head1 LICENSE

GPL version 2.

=cut

1;
