# Copyright SUSE LLC
# SPDX-License-Identifier: GPL-2.0-or-later

package Dashboard::Controller::API::Incidents;
use Mojo::Base 'Mojolicious::Controller', -signatures;

use Mojo::JSON qw(true false);

sub sync ($self) {
  $self = $self->openapi->valid_input or return;
  my $incidents = $self->req->json;
  $self->incidents->sync($incidents, $self->every_param('type'));

  # Disabled to test without cleanup in production
  #$self->jobs->cleanup_aggregates;

  $self->render(json => {message => 'Ok'});
}

sub list ($self) {
  $self = $self->openapi->valid_input or return;    # uncoverable branch true
  my $type    = $self->param('type');
  my $options = defined $type ? {type => $type} : {exclude_type => 'increment'};
  $self->render(json => _fix_booleans($self->incidents->find($options)));
}

sub show ($self) {
  $self = $self->openapi->valid_input or return;
  my $key = {number => $self->param('incident'), project => $self->param('project'), type => $self->param('type')};
  return unless defined(my $id = $self->incident_id($key, status => 404, error => 'Incident not found'));

  my $incident = $self->incidents->incident_for($key);
  $incident->{channels} = $self->incidents->channels_for_incident($id);
  delete $incident->{id};
  ($incident) = @{_fix_booleans([$incident])};
  $self->render(json => $incident);
}

sub update ($self) {
  $self = $self->openapi->valid_input or return;
  my $incident = $self->req->json;
  $self->incidents->update($incident);
  $self->render(json => {message => 'Ok'});
}

sub update_rejection_reason ($self) {
  $self = $self->openapi->valid_input or return;
  my $key = {number => $self->param('incident'), project => $self->param('project'), type => $self->param('type')};
  return unless defined(my $incident_id = $self->incident_id($key, status => 404, error => 'Incident not found'));

  my $payload = $self->req->json;
  $self->incidents->update_rejection_reason($incident_id, $payload->{rejection_reason});

  $self->render(json => {message => 'Ok'});
}

sub _fix_booleans ($incidents) {
  for my $incident (@$incidents) {
    for my $field (qw(approved emu isActive inReview inReviewQAM embargoed)) {
      $incident->{$field} = $incident->{$field} ? true : false;
    }
  }

  return $incidents;
}

1;
