package RT::REST2::Resource::ExternalCharts;

use strict;
use warnings;

use Moose;
use namespace::autoclean;
use JSON ();
use RT::REST2::Util qw(error_as_json);

extends 'RT::REST2::Resource';

# GET /REST/2.0/externalcharts: the external charts the current user may
# see (see RT::Extension::ExternalChart). Charts whose "allow" says no, and
# charts whose definition has a problem, are left out. No SQL, database
# names or "allow" code are sent: only what a client needs to ask for a
# chart's data.

sub dispatch_rules {
    Path::Dispatcher::Rule::Regex->new(
        regex => qr{^/externalcharts/?$},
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
    my $self  = shift;
    my $cu    = $self->current_user;
    my $class = 'RT::Extension::ExternalChart';
    my @charts;
    for my $name ( $class->Names ) {
        my ( $def, $problem ) = $class->Chart($name);
        next if $problem;
        next if $def->{allow} && !$def->{allow}->( $cu->UserObj );
        push @charts, {
            name    => "$name",
            # Only when set: the title localized like the filter labels, the notes as written.
            ( defined $def->{title} ? ( title => $cu->loc( $def->{title} ) ) : () ),
            ( defined $def->{notes} && length $def->{notes} ? ( notes => "$def->{notes}" ) : () ),
            filters => [
                map {
                    my $f = $_;
                    {
                        name    => "$f->{name}",
                        label   => $cu->loc( $f->{label} ),
                        default => "$f->{default}",
                        options => [ map { { key => "$_->{key}", label => $cu->loc( $_->{label} ) } } @{ $f->{options} } ],
                    }
                } $class->Filters($def)
            ],
            _url => RT::REST2->base_uri . '/externalchart/' . _escape($name),
        };
    }
    return JSON::to_json( { count => scalar @charts, items => \@charts }, { pretty => 1 } );
}

sub _escape {
    my $s = shift;
    $s =~ s/([^A-Za-z0-9\-._~])/sprintf '%%%02X', ord $1/ge;
    return $s;
}

__PACKAGE__->meta->make_immutable;

1;
