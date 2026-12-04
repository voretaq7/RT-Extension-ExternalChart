#!/usr/bin/env perl
# Tests for RT::Extension::ExternalChart's Perl library, against a real RT
# install, with nothing but this extension: no database connection is made,
# so RT::Extension::ExternalDB isn't needed (the test registers
# %ExternalDatabases itself, the way that extension would, so chart
# definitions can name a database).
#
#   RTPATH=/opt/rt6 prove -v claude-tests/externalchart.t
#
# It loads lib/ from this checkout. The InGroup and REST2 tests create a few
# users, groups and an auth token (names starting "ExternalChart test") in
# RT's database and disable or delete them at the end; run it against a test
# RT.
#
# Covered: Statistic (mean, median, min, max, percentiles as PostgreSQL's
# percentile_cont), FillSQL, Filters, Lines, Axis, Chart and Names, every
# problem the configuration check reports (_Problem), the startup check
# (errors and warnings logged), InGroup, Data and TSV up to the query (dates,
# filters, allow, every error; a database that can't be opened), and the
# REST2 endpoints /externalcharts and /externalchart/NAME (through REST2's
# own PSGI app, with an auth token; no web server). A chart's data from a
# real database is tested with RT-Extension-ExternalDB and the example
# database (ExternalChart-Example).

use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;

my $rtpath = $ENV{RTPATH} || '/opt/rt';
use lib ();
lib->import( "$rtpath/local/lib", "$rtpath/lib", "$FindBin::Bin/../lib" );

binmode $_, ':encoding(UTF-8)' for \*STDOUT, \*STDERR, Test::More->builder->output, Test::More->builder->failure_output;

require RT;
RT::LoadConfig();
require RT::Extension::ExternalChart;    # registers %ExternalCharts
my $X = 'RT::Extension::ExternalChart';

# %ExternalDatabases is RT::Extension::ExternalDB's option; register it the
# same way so definitions can name a database. No connection is ever made.
RT->Config->RegisterPluginConfig(
    Plugin  => 'ExternalChartTests',
    Content => [ { Name => 'ExternalDatabases' } ],
    Meta    => { ExternalDatabases => { Type => 'HASH' } },
) unless RT->Config->Meta('ExternalDatabases');
RT->Config->Set( ExternalDatabases => (
    sales => { DSN => 'dbi:SQLite:dbname=:memory:' },
    # Can't be opened: with RT::Extension::ExternalDB the connection fails;
    # without it there is no connection to ask for. A query error either way.
    down  => { DSN => 'dbi:SQLite:dbname=/nonexistent-externalchart-test/x.db' },
) );
RT->Config->Set( ExternalCharts => () );
RT->Config->Set( LogToSTDERR => undef );    # the test captures the log itself
RT->Config->Set( LogToFile   => undef );

RT::Init();

# RT::Init puts installed plugins' lib/ first; keep this checkout's ahead of
# an installed copy, for the modules REST2 loads later (its resources).
unshift @INC, "$FindBin::Bin/../lib";

# Capture RT's log
our @LOG;
{
    package CaptureLog;
    use parent -norequire, 'Log::Dispatch::Output';
    sub new { my ( $class, %args ) = @_; my $self = bless {}, $class; $self->_basic_init(%args); return $self }
    sub log_message { my ( $self, %p ) = @_; push @main::LOG, "[$p{level}] $p{message}" }
}
RT->Logger->add( CaptureLog->new( name => 'externalchart-test', min_level => 'debug' ) );
sub logged { my $re = shift; return scalar grep { $_ =~ $re } @LOG }

# A valid definition to start from in the problem tests.
sub base { return { database => 'sales', sql => 'SELECT 1', labels => 'period', series => 'sku', value => 'n', @_ } }
sub problem { return RT::Extension::ExternalChart::_Problem(shift) }

# ---------------------------------------------------------------- Statistic
subtest 'Statistic' => sub {
    my @x = ( 7, 3, 10, 1, 5, 9, 2, 8, 4, 6 );    # 1 .. 10, unsorted
    is $X->Statistic( 'mean', @x ),   5.5, 'mean';
    is $X->Statistic( 'median', @x ), 5.5, 'median of an even count is the midpoint';
    is $X->Statistic( 'median', 3, 1, 2 ), 2, 'median of an odd count is the middle value';
    is $X->Statistic( 'min', @x ), 1,  'min';
    is $X->Statistic( 'max', @x ), 10, 'max';
    is $X->Statistic( 'p0', @x ),   1,  'p0 is the minimum';
    is $X->Statistic( 'p100', @x ), 10, 'p100 is the maximum';
    is $X->Statistic( 'p50', @x ), $X->Statistic( 'median', @x ), 'p50 is the median';
    # percentile_cont: position (n-1)*p, linear between the two nearest
    cmp_ok abs( $X->Statistic( 'p90', @x ) - 9.1 ), '<', 1e-9, 'p90 interpolated (9.1, as percentile_cont)';
    cmp_ok abs( $X->Statistic( 'p25', @x ) - 3.25 ), '<', 1e-9, 'p25 interpolated (3.25)';
    cmp_ok abs( $X->Statistic( 'p99.5', @x ) - 9.955 ), '<', 1e-9, 'decimal percentile (p99.5)';
    is $X->Statistic( 'p90', 42 ), 42, 'one value: every statistic is that value';
    is $X->Statistic( 'mean', -2, 2 ), 0, 'negative numbers';
    is $X->Statistic('mean'), undef, 'no numbers: undef';
    is $X->Statistic( 'mode', @x ), undef, 'unknown statistic: undef';
    is $X->Statistic( 'p', @x ),    undef, "'p' without a number: undef";
};

# ---------------------------------------------------------------- FillSQL
subtest 'FillSQL' => sub {
    is $X->FillSQL( 'SELECT * FROM t WHERE {division} AND x = 1', { division => "productline = 'Widgets'" } ),
        "SELECT * FROM t WHERE (productline = 'Widgets') AND x = 1", 'marker replaced, in parentheses';
    is $X->FillSQL( '{a} OR {b} OR {a}', { a => 'x', b => 'y' } ), '(x) OR (y) OR (x)', 'several markers, repeated';
    is $X->FillSQL( 'WHERE {region} AND {other}', { region => 'r' } ), 'WHERE (r) AND {other}', 'a marker without a fragment is left as it is';
    is $X->FillSQL( "WHERE s = '{1x}' AND j = '{ \"k\": 1 }'", { '1x' => 'no' } ), "WHERE s = '{1x}' AND j = '{ \"k\": 1 }'",
        'only {name} with a letter or _ first is a marker';
    is $X->FillSQL( 'no markers', {} ), 'no markers', 'SQL without markers unchanged';
};

# ---------------------------------------------------------------- Filters
subtest 'Filters' => sub {
    my $def = base(
        sql     => 'SELECT ... WHERE {division} AND {region}',
        filters => [
            division => { label => 'Division', default => 'div2', options => [
                all  => { label => 'All',        sql => '1=1' },
                div1 => { label => 'Division 1', sql => "productline IN ('Widgets')" },
                div2 => { label => 'Division 2', sql => "productline IN ('Cogs')" },
            ] },
            region => { options => [ north => { label => 'North', sql => "r = 'N'" }, south => { label => 'South', sql => "r = 'S'" } ] },
        ],
    );
    my @f = $X->Filters($def);
    is scalar @f, 2, 'two filters';
    is_deeply [ map { $_->{name} } @f ], [ 'division', 'region' ], 'in the order given';
    is $f[0]{label},   'Division', 'label';
    is $f[0]{default}, 'div2',     'default as given';
    is_deeply [ map { $_->{key} } @{ $f[0]{options} } ], [ 'all', 'div1', 'div2' ], 'options in order';
    is_deeply $f[0]{options}[1], { key => 'div1', label => 'Division 1', sql => "productline IN ('Widgets')" }, 'an option: key, label, sql';
    is $f[1]{label},   'region', 'no label: the name';
    is $f[1]{default}, 'north',  'no default: the first option';
    is_deeply [ $X->Filters( base() ) ], [], 'no filters: empty list';
};

# ---------------------------------------------------------------- Lines and Axis
subtest 'Lines and Axis' => sub {
    my $def = base(
        series => undef, value => undef,
        values => [ { column => 'shipments', label => 'Shipments' }, { column => 'rate', label => 'Error rate', axis => 'right' }, { column => 'plain' } ],
        lines  => [
            'Target'   => 250,
            'Average'  => { stat => 'mean', of => 'totals' },
            'High'     => { stat => 'p90', of => 'Error rate', color => '#0066CCB3', hidden => 1 },
            'From SQL' => { sql => 'SELECT 3', axis => 'right' },
            'Plain'    => { stat => 'max', of => 'plain' },
        ],
    );
    my @l = $X->Lines($def);
    is_deeply [ map { $_->{label} } @l ], [ 'Target', 'Average', 'High', 'From SQL', 'Plain' ], 'in the order given';
    is_deeply $l[0], { label => 'Target', value => 250, color => '#FF0000B3', axis => 'left' }, 'a number is { value }, with the default colour, on the left';
    is $l[1]{stat}, 'mean', 'stat';
    is $l[1]{of},   'totals', 'of';
    is $l[2]{color}, '#0066CCB3', 'own colour kept';
    is $l[2]{hidden}, 1, 'hidden kept';
    is $l[2]{axis}, 'right', "'of' a right-axis column (by label): right axis";
    is $l[3]{axis}, 'right', 'axis given: kept';
    is $l[4]{axis}, 'left', "'of' a column without a label (by column name), left axis";
    { no warnings 'once'; is $RT::Extension::ExternalChart::DEFAULT_LINE_COLOR, '#FF0000B3', 'default line colour'; }

    is $X->Axis( $def, 'Error rate' ), 'right', 'Axis: a right-axis column by label';
    is $X->Axis( $def, 'Shipments' ),  'left',  'Axis: a left column';
    is $X->Axis( $def, 'plain' ),      'left',  'Axis: by column name when there is no label';
    is $X->Axis( $def, 'nope' ),       'left',  'Axis: unknown label: left';
    is $X->Axis( $def, undef ),        'left',  'Axis: no label: left';
    is $X->Axis( base(), 'x' ),        'left',  'Axis: no values: left';
    is_deeply [ $X->Lines( base() ) ], [], 'no lines: empty list';
};

# ---------------------------------------------------------------- Chart and Names
subtest 'Chart and Names' => sub {
    my $good = base();
    my $bad  = { database => 'sales', sql => 'SELECT 1' };
    RT->Config->Set( ExternalCharts => ( 'zeta' => $good, 'alpha' => $bad ) );
    is_deeply [ $X->Names ], [ 'alpha', 'zeta' ], 'Names: sorted';
    my ( $def, $problem ) = $X->Chart('zeta');
    is $def, $good, 'Chart: the definition';
    is $problem, '', '... and no problem';
    ( $def, $problem ) = $X->Chart('alpha');
    is $def, $bad, 'Chart: a definition with a problem';
    is $problem, "no 'labels'", '... and the problem';
    is_deeply [ $X->Chart('missing') ], [], 'Chart: unknown name: empty list';
    is_deeply [ $X->Chart(undef) ], [], 'Chart: no name: empty list';
    RT->Config->Set( ExternalCharts => () );
    is_deeply [ $X->Names ], [], 'Names: none configured';
};

# ---------------------------------------------------------------- _Problem
subtest 'valid definitions' => sub {
    is problem( base() ), '', 'series and value';
    is problem( base( rank => 5 ) ), '', 'rank';
    is problem( base( rank => 5, other => qr/^Other/ ) ), '', 'rank and other';
    is problem( base( description => 'sku_text' ) ), '', 'description with series';
    is problem( base( series => undef, value => undef, values => [ { column => 'a' }, { column => 'b', label => 'B', axis => 'right', color => '#112233', description => 'b_note' } ] ) ), '', 'values';
    is problem( base( lines => [ T => 1, A => { stat => 'mean', of => 'totals' }, P => { stat => 'p99.5', of => 'values' }, S => { sql => 'SELECT 1', axis => 'right', hidden => 0, color => '#11223344' } ] ) ), '', 'lines';
    is problem( base( sql => 'SELECT {d}', filters => [ d => { label => 'D', default => 'x', options => [ x => { label => 'X', sql => '1=1' }, 'y-1.z' => { label => 'Y', sql => '1=0' } ] } ] ) ), '', 'filters';
    is problem( base( sql => 'SELECT 1', lines => [ L => { sql => 'SELECT {d}' } ], filters => [ d => { options => [ x => { label => 'X', sql => '1' } ] } ] ) ), '', "a filter used only in a line's SQL";
    is problem( base( allow => sub {1}, cache => 300 ) ), '', 'allow and cache';
    is problem( base( title => 'T' x 200, notes => "Line one.\nLine [two]: ~50% of 'x'." . ( 'n' x 1950 ) ) ), '', 'title (200 characters) and notes (several lines, 2000 characters)';
    is problem( base( notes => '' ) ), '', 'empty notes';
};

subtest 'every problem the check reports' => sub {
    my $opts = [ x => { label => 'X', sql => '1=1' } ];
    my @cases = (
        [ 'not a hash',                  [],                                            'the definition must be a hash' ],
        [ 'no database',                 base( database => undef ),                     "no 'database'" ],
        [ 'no sql',                      base( sql => '' ),                             "no 'sql'" ],
        [ 'no labels',                   base( labels => undef ),                       "no 'labels'" ],
        [ 'unknown database',            base( database => 'nope' ),                    "no database named 'nope' in %ExternalDatabases" ],
        [ 'values not a list',           base( series => undef, values => 'x' ),        "'values' must be a list of { column => ..., label => ... }" ],
        [ 'values: empty',               base( series => undef, values => [] ),         "'values' must be a list of { column => ..., label => ... }" ],
        [ 'values: no column',           base( series => undef, values => [ { label => 'L' } ] ), "'values' must be a list of { column => ..., label => ... }" ],
        [ 'values and series',           base( values => [ { column => 'a' } ] ),       "'values' and 'series' can't be used together" ],
        [ 'values: bad axis',            base( series => undef, values => [ { column => 'a', axis => 'top' } ] ), "'values': column 'a': 'axis' must be left or right" ],
        [ 'values: bad colour',          base( series => undef, values => [ { column => 'a', color => 'red' } ] ), "'values': column 'a': 'color' must be #RRGGBB or #RRGGBBAA" ],
        [ 'values: bad description',     base( series => undef, values => [ { column => 'a', description => '' } ] ), "'values': column 'a': 'description' must be a column name" ],
        [ 'values: chart description',   base( series => undef, values => [ { column => 'a' } ], description => 'd' ), "with 'values', put 'description' on each column: values => [ { column => ..., description => '...' } ]" ],
        [ 'series without value',        base( value => undef ),                        "'series' needs 'value'" ],
        [ 'neither',                     base( series => undef, value => undef ),       "needs 'values', or 'series' and 'value'" ],
        [ 'rank without series',         base( series => undef, value => undef, values => [ { column => 'a' } ], rank => 3 ), "'rank' needs 'series'" ],
        [ 'other without rank',          base( other => qr/x/ ),                        "'other' needs 'rank'" ],
        [ 'other not a pattern',         base( rank => 3, other => 'Other' ),           "'other' must be a qr// pattern" ],
        [ 'bad description',             base( description => [] ),                     "'description' must be a column name" ],
        [ 'lines not pairs',             base( lines => [ 'A' ] ),                      "'lines' must be a list of label => line pairs" ],
        [ 'lines not a list',            base( lines => { A => 1 } ),                   "'lines' must be a list of label => line pairs" ],
        [ 'line label not text',         base( lines => [ [] => 1 ] ),                  "'lines': each label must be text (got ARRAY)" ],
        [ 'line label empty',            base( lines => [ '' => 1 ] ),                  "'lines': each label must be text (got nothing)" ],
        [ 'line not number or hash',     base( lines => [ A => [] ] ),                  "line 'A' must be a number or a hash" ],
        [ 'line: no kind',               base( lines => [ A => { color => '#112233' } ] ), "line 'A' needs one of a number, 'stat' or 'sql'" ],
        [ 'line: two kinds',             base( lines => [ A => { value => 1, sql => 'x' } ] ), "line 'A' needs one of a number, 'stat' or 'sql'" ],
        [ 'line: unknown setting',       base( lines => [ A => { value => 1, width => 2 } ] ), "line 'A': unknown setting 'width'" ],
        [ 'line: not a number',          base( lines => [ A => 'lots' ] ),              "line 'A': 'lots' is not a number" ],
        [ 'line: unknown stat',          base( lines => [ A => { stat => 'mode', of => 'totals' } ] ), "line 'A': 'stat' must be mean, median, min, max or p0 .. p100" ],
        [ 'line: percentile over 100',   base( lines => [ A => { stat => 'p101', of => 'totals' } ] ), "line 'A': 'stat' must be mean, median, min, max or p0 .. p100" ],
        [ 'line: stat without of',       base( lines => [ A => { stat => 'mean' } ] ),  "line 'A': 'stat' needs 'of' (totals, values, or a dataset's label)" ],
        [ 'line: of without stat',       base( lines => [ A => { value => 1, of => 'totals' } ] ), "line 'A': 'of' is only for 'stat'" ],
        [ 'line: empty sql',             base( lines => [ A => { sql => ' ' } ] ),      "line 'A': 'sql' is empty" ],
        [ 'line: bad axis',              base( lines => [ A => { value => 1, axis => 'up' } ] ), "line 'A': 'axis' must be left or right" ],
        [ 'line: bad hidden',            base( lines => [ A => { value => 1, hidden => 'yes' } ] ), "line 'A': 'hidden' must be 0 or 1" ],
        [ 'line: bad colour',            base( lines => [ A => { value => 1, color => 'blue' } ] ), "line 'A': 'color' must be #RRGGBB or #RRGGBBAA" ],
        [ 'filters not pairs',           base( filters => [ 'd' ] ),                    "'filters' must be a list of name => { ... } pairs" ],
        [ 'filter: bad name',            base( filters => [ '1d' => {} ] ),             "'filters': a filter's name must be letters, digits and _ (got '1d')" ],
        [ 'filter: reserved name',       base( filters => [ Start => {} ] ),            "filter 'Start': the name is used by the chart itself (Chart, Start, End)" ],
        [ 'filter: listed twice',        base( sql => '{d}', filters => [ d => { options => $opts }, d => { options => $opts } ] ), "filter 'd' is listed twice" ],
        [ 'filter: not a hash',          base( filters => [ d => [] ] ),                "filter 'd' must be a hash" ],
        [ 'filter: unknown setting',     base( filters => [ d => { options => $opts, multi => 1 } ] ), "filter 'd': unknown setting 'multi'" ],
        [ 'filter: label not text',      base( filters => [ d => { label => [], options => $opts } ] ), "filter 'd': 'label' must be text" ],
        [ 'filter: no options',          base( filters => [ d => { label => 'D' } ] ),  "filter 'd': 'options' must be a list of key => { label => ..., sql => ... } pairs" ],
        [ 'filter: bad option key',      base( filters => [ d => { options => [ 'a b' => { label => 'X', sql => '1' } ] } ] ), "filter 'd': an option's key must be letters, digits, _, - and . (got 'a b')" ],
        [ 'filter: option twice',        base( filters => [ d => { options => [ x => { label => 'X', sql => '1' }, x => { label => 'Y', sql => '2' } ] } ] ), "filter 'd': option 'x' is listed twice" ],
        [ 'filter: option not a hash',   base( filters => [ d => { options => [ x => 'X' ] } ] ), "filter 'd': option 'x' must be { label => ..., sql => ... }" ],
        [ 'filter: option unknown key',  base( filters => [ d => { options => [ x => { label => 'X', sql => '1', note => 'n' } ] } ] ), "filter 'd': option 'x': unknown setting 'note'" ],
        [ 'filter: option no label',     base( filters => [ d => { options => [ x => { sql => '1' } ] } ] ), "filter 'd': option 'x' needs a 'label'" ],
        [ 'filter: option no sql',       base( filters => [ d => { options => [ x => { label => 'X', sql => ' ' } ] } ] ), "filter 'd': option 'x' needs 'sql'" ],
        [ 'filter: bad default',         base( sql => '{d}', filters => [ d => { default => 'z', options => [ y => { label => 'Y', sql => '1' }, x => { label => 'X', sql => '1' } ] } ] ), "filter 'd': 'default' must be one of its options (x, y)" ],
        [ 'filter: not used',            base( filters => [ d => { options => $opts } ] ), "filter 'd' isn't used: put {d} in the SQL" ],
        [ 'marker without filter',       base( sql => 'SELECT {region}' ),              "the SQL has {region}, but there is no filter 'region'" ],
        [ "marker in a line's SQL",      base( lines => [ L => { sql => 'SELECT {zone}' } ] ), "the SQL has {zone}, but there is no filter 'zone'" ],
        [ 'allow not a sub',             base( allow => 'Admins' ),                     "'allow' must be a sub" ],
        [ 'cache not seconds',           base( cache => '5m' ),                         "'cache' must be a number of seconds" ],
        [ 'title not text',              base( title => ['T'] ),                        "'title' must be one line of text, at most 200 characters" ],
        [ 'title empty',                 base( title => '' ),                           "'title' must be one line of text, at most 200 characters" ],
        [ 'title two lines',             base( title => "Top\nSKUs" ),                  "'title' must be one line of text, at most 200 characters" ],
        [ 'title too long',              base( title => 'T' x 201 ),                    "'title' must be one line of text, at most 200 characters" ],
        [ 'notes not text',              base( notes => { a => 1 } ),                   "'notes' must be text, at most 2000 characters" ],
        [ 'notes too long',              base( notes => 'n' x 2001 ),                   "'notes' must be text, at most 2000 characters" ],
    );
    is problem( $_->[1] ), $_->[2], $_->[0] for @cases;
};

# ---------------------------------------------------------------- the startup check
subtest 'startup check (logged problems)' => sub {
    my $check = RT->Config->Meta('ExternalCharts')->{PostLoadCheck};
    is ref $check, 'CODE', 'the check is registered';
    my $run = sub { @LOG = (); RT->Config->Set( ExternalCharts => @_ ); $check->( RT->Config ); return @LOG };
    my @plugins = @{ RT->Config->Get('Plugins') || [] };

    RT->Config->Set( Plugins => grep { $_ ne 'RT::Extension::ExternalDB' } @plugins );
    $run->( good => base() );
    ok logged(qr/\[error\] RT::Extension::ExternalChart needs RT::Extension::ExternalDB/), 'without ExternalDB in Plugins: an error says so';

    RT->Config->Set( Plugins => @plugins, 'RT::Extension::ExternalDB' );
    $run->( good => base() );
    is scalar @LOG, 0, 'ExternalDB listed and a valid chart: nothing logged' or diag explain \@LOG;
    $run->( broken => base( labels => undef ), odd => base( colour => 'red' ) );
    ok logged(qr/\[error\] External chart 'broken': no 'labels'/), 'a definition with a problem: error naming the chart and the problem';
    ok logged(qr/\[warning\] External chart 'odd': unknown setting 'colour'/), 'an unknown setting: warning';
    ok !logged(qr/External chart 'broken': unknown setting/), '... no warnings for a chart that already has an error';
    $run->( good => base( title => 'T', notes => 'N', cache => 60, allow => sub {1}, description => 'd', lines => [ A => 1 ], rank => 2, other => qr/x/ ) );
    is scalar @LOG, 0, 'every known setting: no warning' or diag explain \@LOG;

    # Not a hash (a config file that sets it as a list or a scalar): RT won't
    # store that through Set, so hand the check a config that returns it.
    {
        package FakeConfig;
        sub new { my ( $class, %v ) = @_; return bless {%v}, $class }
        sub Get { return $_[0]{ $_[1] } }
    }
    @LOG = ();
    $check->( FakeConfig->new( ExternalCharts => [ 'a', 'b' ], Plugins => ['RT::Extension::ExternalDB'] ) );
    ok logged(qr/\[error\] %ExternalCharts must be a hash/), 'not a hash: error';
    is scalar @LOG, 1, '... and nothing else';
    @LOG = ();
    $check->( FakeConfig->new( Plugins => [] ) );
    is scalar @LOG, 0, 'not set at all: nothing logged';

    RT->Config->Set( Plugins => @plugins );
    RT->Config->Set( ExternalCharts => () );
};

# ---------------------------------------------------------------- InGroup
subtest 'InGroup' => sub {
    my $tag = "ExternalChart test $$";
    my $user = RT::User->new( RT->SystemUser );
    my ( $uid, $msg ) = $user->Create( Name => "$tag user", Privileged => 1 );
    ok $uid, 'test user' or diag $msg;
    my $other = RT::User->new( RT->SystemUser );
    $other->Create( Name => "$tag other" );
    my ( %g, @made );
    for my $name ( 'Analysts', 'Managers', 'Everyone' ) {
        my $g = RT::Group->new( RT->SystemUser );
        my ( $gid, $m ) = $g->CreateUserDefinedGroup( Name => "$tag $name" );
        ok $gid, "group $name" or diag $m;
        $g{$name} = $g; push @made, $g;
    }
    $g{Analysts}->AddMember( $user->PrincipalId );
    $g{Everyone}->AddMember( $g{Analysts}->PrincipalId );    # Analysts inside Everyone

    ok $X->InGroup( $user, "$tag Analysts" ),  'a direct member';
    ok $X->InGroup( $user, "$tag Everyone" ),  'a member through another group';
    ok !$X->InGroup( $user, "$tag Managers" ), 'not a member';
    ok !$X->InGroup( $other, "$tag Analysts" ), 'another user is not';
    ok !$X->InGroup( $user, "$tag No Such Group" ), 'a group that does not exist';
    ok !$X->InGroup( undef, "$tag Analysts" ), 'no user';
    ok !$X->InGroup( RT::User->new( RT->SystemUser ), "$tag Analysts" ), 'a user that is not loaded';

    # leave nothing behind that matters: disable what we made
    $_->SetDisabled(1) for @made;
    $user->SetDisabled(1); $other->SetDisabled(1);
};

# ---------------------------------------------------------------- Data and TSV (no database)
# Charts for the Data and REST2 tests. None of them reaches a database:
# "down" can't be opened, the others stop before the query.
my $DIVISION = [ division => { label => 'Division', default => 'all', options => [
    all  => { label => 'All divisions', sql => '1=1' },
    div1 => { label => 'Division 1',    sql => "productline IN ('Widgets')" },
] } ];
my $ALLOWED = 'nobody';    # the user "private" lets in (set by the REST2 tests)
my %CHARTS = (
    down     => base( database => 'down' ),
    filtered => base( database => 'down', sql => 'SELECT {division}', filters => $DIVISION ),
    broken   => { database => 'sales', sql => 'SELECT 1' },                         # no 'labels'
    private  => base( database => 'down', allow => sub { $_[0]->Name eq $ALLOWED } ),
    described => base( database => 'down', title => 'Returns per month',
        notes => qq{Units returned, by the month received.\n"Other" is [everything] else; ~ the current month is partial.} ),
    'bad-title' => base( database => 'down', title => "Two\nlines" ),
);

subtest 'Data and TSV: everything up to the query' => sub {
    RT->Config->Set( ExternalCharts => %CHARTS );
    my $cu = RT->SystemUser;
    my $data = sub { my ( $code, $r ) = $X->Data( CurrentUser => $cu, @_ ); return ( $code, $r ) };
    my $tz    = RT::Date->new($cu)->Timezone('user');
    my $today = DateTime->today( time_zone => $tz );
    my ( $ystart, $yend ) = ( $today->clone->subtract( years => 1, end_of_month => 'limit' )->ymd, $today->ymd );

    ok !eval { $X->Data( Chart => 'down' ); 1 } && $@ =~ /needs a CurrentUser/, 'no CurrentUser: dies';

    my ( $code, $r ) = $data->( Chart => 'no-such-chart' );
    is $code, 404, 'unknown chart: 404';
    is_deeply $r, { error => 'Unknown chart: no-such-chart', start => $ystart, end => $yend, filters => {} },
        '... the error, the default period (the trailing year, in the user\'s time zone) and no filters';

    @LOG = ();
    ( $code, $r ) = $data->( Chart => 'broken' );
    is $code, 500, 'a definition with a problem: 500';
    is $r->{error}, 'The chart broken is not set up correctly.', '... and says so';
    ok logged(qr/\[error\] External chart 'broken': no 'labels'/), '... and logs the problem';

    ( $code, $r ) = $data->( Chart => 'private', Start => 'nonsense' );
    is $code, 403, 'allow says no: 403 (before the dates are looked at)';
    is $r->{error}, 'Permission Denied', '... Permission Denied';
    ( $code, $r ) = $data->( Chart => 'no-such-chart', Start => 'nonsense' );
    is $code, 404, 'unknown chart and a bad date: 404 first';

    ( $code, $r ) = $data->( Chart => 'down', Start => 'nonsense' );
    is_deeply [ $code, $r->{error}, $r->{start}, $r->{end} ], [ 400, 'Start: "nonsense" is not a date.', 'nonsense', $yend ],
        'a Start that isn\'t a date: 400, and what was given is echoed';
    ( $code, $r ) = $data->( Chart => 'down', End => '2026-02-30' );
    is_deeply [ $code, $r->{error} ], [ 400, 'End: "2026-02-30" is not a date.' ], 'an impossible End: 400';
    ( $code, $r ) = $data->( Chart => 'down', Start => '2026-06-30', End => '2026-01-01' );
    is_deeply [ $code, $r->{error} ], [ 400, 'Start must not be after End.' ], 'Start after End: 400';
    ( $code, $r ) = $data->( Chart => 'down', Start => '', End => '2026-01-01' );
    is $code, 400, 'an empty Start (given, but blank): 400, not the default';

    @LOG = ();
    ( $code, $r ) = $data->( Chart => 'down', Start => '01/02/2026', End => '2026-01-31' );
    is_deeply [ $code, $r ], [ 502, { error => 'Could not load the chart data.', start => '2026-01-02', end => '2026-01-31', filters => {} } ],
        'the database can\'t be opened: 502; dates with slashes are month first';
    ok logged(qr/\[error\] ExternalChartData down: /), '... and the failure is logged';
    ( $code, $r ) = $data->( Chart => 'down', Start => 'yesterday', End => 'today' );
    is_deeply [ $r->{start}, $r->{end} ], [ $today->clone->subtract( days => 1 )->ymd, $yend ], 'relative dates, in the user\'s time zone';

    ( $code, $r ) = $data->( Chart => 'filtered' );
    is_deeply [ $code, $r->{filters} ], [ 502, { division => 'all' } ], 'a filter not given: its default, echoed';
    ( $code, $r ) = $data->( Chart => 'filtered', Filters => { division => 'div1', other => 'ignored' } );
    is_deeply [ $code, $r->{filters} ], [ 502, { division => 'div1' } ], 'a filter choice: echoed; other keys ignored';
    ( $code, $r ) = $data->( Chart => 'filtered', Filters => { division => 'nope' } );
    is_deeply [ $code, $r->{error}, $r->{filters} ], [ 400, 'Division: "nope" is not one of the choices.', { division => 'nope' } ],
        'not one of the options: 400';
    ( $code, $r ) = $data->( Chart => 'filtered', Filters => { division => [ 'div1', 'all' ] } );
    is_deeply [ $code, $r->{error} ], [ 400, 'Division: "div1, all" is not one of the choices.' ], 'given twice: not an option, 400';
    ( $code, $r ) = $data->( Chart => 'filtered', Filters => { division => '' } );
    is_deeply [ $code, $r->{filters} ], [ 502, { division => 'all' } ], 'given empty: the default';

    my @tsv = $X->TSV( CurrentUser => $cu, Chart => 'down', Start => 'nonsense' );
    is_deeply \@tsv, [ 400, 'Start: "nonsense" is not a date.' ], 'TSV on an error: ( status, message )';
    @tsv = $X->TSV( CurrentUser => $cu, Chart => 'no-such-chart' );
    is_deeply \@tsv, [ 404, 'Unknown chart: no-such-chart' ], 'TSV, unknown chart: 404';
};

# ---------------------------------------------------------------- REST2 endpoints
subtest 'REST2: /externalcharts and /externalchart/NAME' => sub {
    require RT::REST2;
    require Plack::Test;
    require HTTP::Request::Common;
    require JSON;
    RT->Config->Set( ExternalCharts => %CHARTS );

    my $tag  = "ExternalChart test $$";
    my $user = RT::User->new( RT->SystemUser );
    my ( $uid, $msg ) = $user->Create( Name => "$tag rest", Privileged => 1 );
    ok $uid, 'a user for the token' or diag $msg;
    my $token = RT::AuthToken->new( RT->SystemUser );    # the user needs no rights for this
    my ( $tid, $tmsg, $auth ) = $token->Create( Owner => $user->id, Description => "$tag" );
    ok $tid && $auth, 'an auth token' or diag $tmsg;

    my $app  = RT::REST2->to_app;
    my $test = Plack::Test->create($app);
    my $get  = sub {
        my ( $path, %h ) = @_;
        my $res  = $test->request( HTTP::Request::Common::GET( "http://localhost$path", Authorization => "token $auth", %h ) );
        my $json = eval { JSON::from_json( $res->decoded_content ) };
        return ( $res, $json );
    };

    # The list
    $ALLOWED = 'nobody';
    my ( $res, $j ) = $get->('/externalcharts');
    is $res->code, 200, 'GET /externalcharts: 200';
    is_deeply [ sort map { $_->{name} } @{ $j->{items} } ], [ 'described', 'down', 'filtered' ],
        '... the charts this user may see: not "broken" or "bad-title" (a problem), not "private" (allow says no)';
    is $j->{count}, 3, '... count';
    my ($d) = grep { $_->{name} eq 'described' } @{ $j->{items} };
    is_deeply [ sort keys %$d ], [ '_url', 'filters', 'name', 'notes', 'title' ], 'a chart with title and notes: both listed';
    is $d->{title}, 'Returns per month', '... the title';
    is $d->{notes}, qq{Units returned, by the month received.\n"Other" is [everything] else; ~ the current month is partial.},
        '... the notes exactly as written (brackets and ~ not taken as localization syntax)';
    my ($f) = grep { $_->{name} eq 'filtered' } @{ $j->{items} };
    is_deeply $f->{filters}, [ { name => 'division', label => 'Division', default => 'all',
        options => [ { key => 'all', label => 'All divisions' }, { key => 'div1', label => 'Division 1' } ] } ],
        '... a chart\'s filters: name, label, default, options (key, label)';
    like $f->{_url}, qr{/externalchart/filtered$}, '... and its URL';
    my $text = $res->decoded_content;
    ok $text !~ /SELECT|1=1|productline|dbi:|sqlite|database|allow/i, '... no SQL, database or allow code in the response';
    is_deeply [ sort keys %$f ], [ '_url', 'filters', 'name' ], '... a chart without title or notes: only name, filters and _url';

    $ALLOWED = $user->Name;
    ( $res, $j ) = $get->('/externalcharts');
    ok( ( grep { $_->{name} eq 'private' } @{ $j->{items} } ), 'allow says yes for this user: "private" is listed' );
    ( $res, $j ) = $get->('/externalchart/private?Start=2026-01-01&End=2026-01-31');
    is $res->code, 502, '... and its data runs (502 here: no database)';
    $ALLOWED = 'nobody';

    # A chart's data: Data's status and result, plus "message"
    ( $res, $j ) = $get->('/externalchart/no-such-chart');
    is $res->code, 404, 'GET /externalchart/NAME, unknown: 404';
    is_deeply [ $j->{message}, $j->{error} ], [ 'Unknown chart: no-such-chart', 'Unknown chart: no-such-chart' ], '... "message" (as REST2\'s errors) and "error" (as Data)';
    like $res->header('Content-Type'), qr{^application/json}, '... as JSON';
    ( $res, $j ) = $get->('/externalchart/private');
    is_deeply [ $res->code, $j->{message} ], [ 403, 'Permission Denied' ], 'allow says no: 403';
    ( $res, $j ) = $get->('/externalchart/broken');
    is $res->code, 500, 'a definition with a problem: 500';
    ( $res, $j ) = $get->('/externalchart/down?Start=nonsense');
    is_deeply [ $res->code, $j->{start} ], [ 400, 'nonsense' ], 'a bad date: 400, echoed';
    ( $res, $j ) = $get->('/externalchart/filtered?division=nope');
    is_deeply [ $res->code, $j->{filters} ], [ 400, { division => 'nope' } ], 'a bad filter choice: 400';
    ( $res, $j ) = $get->('/externalchart/filtered?division=div1&division=all');
    is_deeply [ $res->code, $j->{error} ], [ 400, 'Division: "div1, all" is not one of the choices.' ], 'a filter given twice: 400';
    ( $res, $j ) = $get->('/externalchart/filtered?Start=01/02/2026&End=2026-01-31&division=div1');
    is_deeply [ $res->code, $j->{start}, $j->{end}, $j->{filters}, $j->{error} ],
        [ 502, '2026-01-02', '2026-01-31', { division => 'div1' }, 'Could not load the chart data.' ],
        'dates and a filter choice reach Data (502: no database)';

    # Authentication and methods
    my $noauth = $test->request( HTTP::Request::Common::GET('http://localhost/externalcharts') );
    is $noauth->code, 401, 'no token: 401';
    $noauth = $test->request( HTTP::Request::Common::GET('http://localhost/externalchart/down') );
    is $noauth->code, 401, 'no token, a chart: 401';
    my $post = $test->request( HTTP::Request::Common::POST( 'http://localhost/externalchart/down', Authorization => "token $auth" ) );
    is $post->code, 405, 'POST: 405';

    # Unprivileged users: 403, as RT's /Helpers/ (the box's data) refuse them
    my $outsider = RT::User->new( RT->SystemUser );
    ( $uid, $msg ) = $outsider->Create( Name => "$tag unprivileged", Privileged => 0 );
    ok $uid, 'an unprivileged user' or diag $msg;
    my $otoken = RT::AuthToken->new( RT->SystemUser );
    my ( undef, undef, $oauth ) = $otoken->Create( Owner => $outsider->id, Description => "$tag" );
    for my $path ( '/externalcharts', '/externalchart/down' ) {
        my $res = $test->request( HTTP::Request::Common::GET( "http://localhost$path", Authorization => "token $oauth" ) );
        my $j   = eval { JSON::from_json( $res->decoded_content ) } || {};
        is_deeply [ $res->code, $j->{message} ], [ 403, 'Permission Denied' ], "unprivileged user, GET $path: 403";
    }

    $_->[0]->Delete, $_->[1]->SetDisabled(1) for [ $token, $user ], [ $otoken, $outsider ];
};

done_testing;
