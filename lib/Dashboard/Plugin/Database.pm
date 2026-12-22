# Copyright SUSE LLC
# SPDX-License-Identifier: GPL-2.0-or-later

package Dashboard::Plugin::Database;
use Mojo::Base 'Mojolicious::Plugin', -signatures;

use Dashboard::Pg;

sub register ($self, $app, $config) {

  # More than one idle handle per process, so nested database use does not reconnect on every request
  my $pg = Dashboard::Pg->new($config->{pg})->log($app->log)->max_connections($config->{pg_max_connections} // 5);
  $app->helper(pg => sub ($c) {$pg});
}

1;
