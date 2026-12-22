# Copyright SUSE LLC
# SPDX-License-Identifier: GPL-2.0-or-later

package Dashboard::Pg;
use Mojo::Base 'Mojo::Pg', -signatures;

use Mojo::IOLoop;
use Mojo::JSON qw(encode_json);
use Mojo::Log;
use Mojo::Util qw(steady_time trim);
use POSIX      qw(ceil);

use constant MAX_BACKOFF => 60;

has log => sub { Mojo::Log->new };

# After a failed connection attempt (e.g. an unresolvable host) every call fails fast until the backoff has passed,
# instead of repeating the blocking connection attempt for every request; a timer retries in the background meanwhile
sub db ($self) {

  # Automatic migrations call back into db() while the first connection is being established
  return $self->SUPER::db if $self->{connecting};

  if (my $retry_at = $self->{retry_at}) {
    my $wait = $retry_at - steady_time;
    die 'Database unavailable, next connection attempt in ' . ceil($wait) . "s\n" if $wait > 0;
  }

  return $self->_connect;
}

sub _backoff ($self, $err) {
  my $backoff = $self->{backoff} ? $self->{backoff} * 2 : 1;
  $backoff = MAX_BACKOFF if $backoff > MAX_BACKOFF;

  $self->{backoff}  = $backoff;
  $self->{retry_at} = steady_time + $backoff;
  $self->log->error(
    encode_json(
      {type => 'db_error', error => trim("$err"), delay => $backoff, message => 'Database connection failed'}
    )
  );

  Mojo::IOLoop->remove($self->{retry_timer}) if $self->{retry_timer};
  $self->{retry_timer} = Mojo::IOLoop->timer(
    $backoff => sub {
      delete $self->{retry_timer};
      eval { $self->_connect };
    }
  );
}

sub _connect ($self) {
  local $self->{connecting} = 1;
  my $db = eval { $self->SUPER::db };
  unless ($db) {
    my $err = $@;
    $self->_backoff($err);
    die $err;
  }
  $self->_reset;
  return $db;
}

sub _reset ($self) {
  return unless delete $self->{backoff};
  delete $self->{retry_at};
  Mojo::IOLoop->remove(delete $self->{retry_timer}) if $self->{retry_timer};
  $self->log->info(encode_json({type => 'db_connected', message => 'Database connection re-established'}));
}

1;
