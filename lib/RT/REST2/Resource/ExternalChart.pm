package RT::REST2::Resource::ExternalChart;

use strict;
use warnings;

use Moose;
use namespace::autoclean;
use JSON ();
use RT::REST2::Util qw(error_as_json);
use Encode ();

extends 'RT::REST2::Resource';

# GET /REST/2.0/externalchart/NAME?Start=...&End=...&<filter>=<key>: a
# chart's data, as RT::Extension::ExternalChart->Data returns it (the same
# JSON as /Helpers/ExternalChartData, which the dashboard box uses). Runs as
# the current user (the auth token's owner), so the chart's "allow" applies.
#
# Errors have Data's status (404 unknown chart, 403 "allow" said no, 400 bad
# dates or filter choice, 500 the chart's definition has a problem, 502 the
# query failed) and its result as the body, plus "message" as REST2's own
# errors have it.

has 'chart_name' => ( is => 'ro', isa => 'Str', required => 1 );

sub dispatch_rules {
    Path::Dispatcher::Rule::Regex->new(
        regex => qr{^/externalchart/([^/]+)/?$},
        block => sub {
            my ($match) = @_;
            return { chart_name => $match->pos(1) };
        },
    ),
}

sub charsets_provided      { [ 'utf-8' ] }
sub default_charset        {   'utf-8'   }
sub allowed_methods        { [ 'GET', 'HEAD' ] }
sub content_types_provided { [ { 'application/json' => 'to_json' } ] }

# Like /Helpers/ExternalChartData (RT's /Helpers/ are for privileged
# users only): unprivileged users get 403.
sub forbidden {
    my $self = shift;
    return 0 if $self->current_user->Privileged;
    return error_as_json( $self->response, 1, $self->current_user->loc('Permission Denied') );
}

sub to_json {
    my $self = shift;
    my $q    = $self->request->query_parameters;    # Hash::MultiValue

    # Each parameter's value; one given twice is passed as a list, which
    # Data treats as not one of a filter's options.
    my %params = map { my @v = $q->get_all($_); ( $_ => @v > 1 ? \@v : $v[0] ) } $q->keys;

    my ( $code, $result ) = RT::Extension::ExternalChart->Data(
        Chart       => $self->chart_name,
        Start       => $params{Start},
        End         => $params{End},
        Filters     => \%params,
        CurrentUser => $self->current_user,
    );
    my $body = JSON::to_json( $code == 200 ? $result : { message => $result->{error}, %$result }, { pretty => 1 } );
    return $body if $code == 200;

    $self->response->content_type('application/json; charset=utf-8');
    $self->response->body( Encode::encode( 'UTF-8', $body ) );
    return \$code;
}

__PACKAGE__->meta->make_immutable;

1;
