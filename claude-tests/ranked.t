#!/usr/bin/env perl
# Ranked charts (series + rank) and their "other" dataset: what
# RT::Extension::ExternalChart makes of the query's rows, without RT or a
# database. RT is a stub here: when loaded, the module only registers its
# JavaScript, CSS and config check, and it logs through RT->Logger.
#
#   prove claude-tests/ranked.t
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;

my @log;
{
    package RT;
    no warnings 'once';
    sub AddJavaScript { }
    sub AddStyleSheets { }
    my $logger = bless {}, 'RT::TestLogger';
    sub Logger { $logger }
    sub Config { bless {}, 'RT::TestConfig' }    # RegisterPluginConfig etc.: nothing
    package RT::TestConfig;
    our $AUTOLOAD;
    sub AUTOLOAD { return }
    sub DESTROY { }
    package RT::TestLogger;
    for my $level (qw(debug info notice warning error crit)) {
        no strict 'refs';
        *$level = sub { shift; push @log, [ $level, join '', @_ ] };
    }
}
require RT::Extension::ExternalChart;

# Localization stub: marks what went through it ("#[_1]" fills in).
my $loc = sub { my ( $s, @a ) = @_; return $s =~ /\[_1\]/ ? do { $s =~ s/\[_1\]/$a[0]/; $s } : "loc($s)" };

my %base = ( labels => 'month', series => 'sku', value => 'n', rank => 1, other => qr/^Other/ );
sub chart {
    my ( $name, $def, @rows ) = @_;
    my @cols = qw(month sku n);
    return RT::Extension::ExternalChart::_ToChart( { %base, %$def }, [ map { my %r; @r{@cols} = @$_; \%r } @rows ], $loc, $name );
}
sub other { ( grep { $_->{other} } @{ $_[0]{datasets} } )[0] }

# ---------------------------------------------------------------- other_label set
@log = ();
my $c = chart( 'labelled', { other_label => 'All other SKUs' },
    [ '2026-01', 'A', 50 ], [ '2026-01', 'Other SKUs', 90 ],
    [ '2026-02', 'B', 60 ], [ '2026-02', 'Other SKUs', 200 ],
    [ '2026-03', 'C', 40 ] );
my $o = other($c);
is $o->{label}, 'loc(All other SKUs)', 'other_label: the legend label (localized)';
is_deeply $o->{names}, [ 'loc(All other SKUs)', 'loc(All other SKUs)', '' ], '... and the tooltip name in each label that has it ("" where none)';
is_deeply $o->{data}, [ 90, 200, 0 ], '... its values';
is_deeply [ map { $_->{label} } @{ $c->{datasets} } ], [ '#1', 'loc(All other SKUs)' ], '... after the ranks, which don\'t include it';
is scalar @log, 0, '... no warning';

@log = ();
$o = other( chart( 'labelled-several', { other_label => 'Rest' },
    [ '2026-01', 'Other A', 10 ], [ '2026-01', 'Other B', 5 ], [ '2026-02', 'Other C', 7 ] ) );
is_deeply [ $o->{label}, $o->{data}, $o->{names} ], [ 'loc(Rest)', [ 15, 7 ], [ 'loc(Rest)', 'loc(Rest)' ] ],
    'other_label with several rows in a label and different values: added up, named by other_label';
is scalar @log, 0, '... no warning (other_label names them)';

# ---------------------------------------------------------------- no other_label: named like any SKU
@log = ();
$c = chart( 'aggregated', {},
    [ '2026-01', 'A', 50 ], [ '2026-01', 'Other SKUs', 90 ],
    [ '2026-02', 'B', 60 ], [ '2026-02', 'Other SKUs', 200 ] );
$o = other($c);
is $o->{label}, 'Other SKUs', 'no other_label: the legend label is the matching row\'s series value (not localized, like any SKU)';
is_deeply $o->{names}, [ 'Other SKUs', 'Other SKUs' ], '... and so is the tooltip name';
is scalar @log, 0, '... one row per label, one value: no warning';

$o = other( chart( 'late', {}, [ '2026-01', 'A', 5 ], [ '2026-02', 'Other SKUs', 9 ] ) );
is_deeply [ $o->{label}, $o->{names}, $o->{data} ], [ 'Other SKUs', [ '', 'Other SKUs' ], [ 0, 9 ] ],
    'the first label without one: the label comes from the first that has one';

$o = other( chart( 'blank', { other => qr/^(?:Other.*)?$/ }, [ '2026-01', 'A', 5 ], [ '2026-01', '', 3 ] ) );
is $o->{label}, 'loc(Other)', 'a matching row with an empty series value: "Other" (localized)';

# ---------------------------------------------------------------- no other_label, and one name can't cover them: a warning
@log = ();
$c = chart( 'several', {},
    [ '2026-01', 'A', 50 ], [ '2026-01', 'Other old', 30 ], [ '2026-01', 'Other new', 20 ],
    [ '2026-02', 'Other old', 9 ] );
$o = other($c);
is_deeply [ $o->{label}, $o->{data}, $o->{names} ], [ 'Other old', [ 50, 9 ], [ 'Other old', 'Other old' ] ],
    'several rows in a label: added up, named by the first';
is_deeply \@log, [ [ warning => "External chart 'several': 'other' matches several rows in one label (2026-01: Other old, Other new), added up, shown as 'Other old'. Set other_label, or have the SQL return one row per label." ] ],
    '... a warning, at warning level, naming the chart, the label and the rows';
@log = ();
chart( 'several', {}, [ '2026-01', 'Other old', 3 ], [ '2026-01', 'Other new', 2 ] );
is scalar @log, 0, '... once per chart (not again on the next request)';

@log = ();
$o = other( chart( 'renamed', {}, [ '2026-01', 'Other old', 30 ], [ '2026-02', 'Other new', 20 ] ) );
is_deeply [ $o->{label}, $o->{names} ], [ 'Other old', [ 'Other old', 'Other new' ] ],
    'different values in different labels: the legend shows the first, each tooltip its own label\'s';
is_deeply \@log, [ [ warning => "External chart 'renamed': 'other' matches different values (Other new, Other old), shown as 'Other old'. Set other_label, or have the SQL return one row per label." ] ],
    '... a warning naming the values';

# ---------------------------------------------------------------- the TSV
$c = chart( 'aggregated', {}, [ '2026-01', 'A', 50 ], [ '2026-01', 'Other SKUs', 90 ] );
my $tsv = RT::Extension::ExternalChart::_ToTSV( { %base }, $c );
like( ( split /\n/, $tsv )[0], qr/\tOther SKUs$/, 'the TSV: the "other" column is headed by its name' );

done_testing;
