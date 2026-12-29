# Copyright SUSE LLC
# SPDX-License-Identifier: GPL-2.0-or-later

use Mojo::Base -strict, -signatures;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test::More;
use Test::Mojo;
use Test::Output qw(stderr_like stdout_like);
use Test::Warnings ':report_warnings';
use Dashboard::Test;
use Time::HiRes ();
use File::Temp  ();
use Mojo::File;

if (!$ENV{TEST_ONLINE}) {    # uncoverable branch true
  plan skip_all => 'set TEST_ONLINE to enable this test';    # uncoverable statement
}

my $dashboard_test = Dashboard::Test->new(online => $ENV{TEST_ONLINE}, schema => 'dashboard_test');
my $config         = $dashboard_test->default_config;
my $t              = Test::Mojo->new(Dashboard => $config);
my $access_log     = sub { $t->app->log->level eq 'info' ? qr/access_log/ : qr/^$/ };

subtest 'Log level coverage' => sub {
  my $old_level = $t->app->log->level;
  $t->app->log->level('info');
  like 'access_log', $access_log->(), 'access_log info branch';
  $t->app->log->level('warn');
  like '', $access_log->(), 'access_log warn branch';
  $t->app->log->level($old_level);
};

subtest 'Production mode' => sub {
  local $ENV{MOJO_MODE} = 'production';
  for my $level (qw(warn info)) {
    my $tp = Test::Mojo->new(Dashboard => $config);
    $tp->app->log->level($level);
    is $tp->app->mode, 'production', "app is in production mode ($level)";
    ok $tp->app->log->short, 'short logging is enabled';
    stderr_like { $tp->get_ok('/')->status_is(200) }
    sub { $tp->app->log->level eq 'info' ? qr/access_log/ : qr/^$/ }
      ->(), "access log caught ($level)";
  }
};

subtest 'Pre-set Request ID' => sub {
  use Mojo::Util qw(monkey_patch);
  my $original = Mojo::Message::Request->can('request_id');
  monkey_patch 'Mojo::Message::Request', request_id => sub {'test-id-123'};
  for my $level (qw(warn info)) {
    my $tr = Test::Mojo->new(Dashboard => $config);
    $tr->app->log->level($level);
    stderr_like {
      $tr->get_ok('/')->status_is(200);
    }
    sub { $tr->app->log->level eq 'info' ? qr/request_id":"test-id-123"/ : qr/^$/ }
      ->(), "custom request id is preserved ($level)";
  }
  monkey_patch 'Mojo::Message::Request', request_id => $original;
};

subtest 'Zero elapsed time log' => sub {
  local $ENV{MOJO_MODE} = 'production';
  for my $level (qw(warn info)) {
    my $tz = Test::Mojo->new(Dashboard => $config);
    $tz->app->log->level($level);
    no warnings 'redefine';
    local *Time::HiRes::tv_interval = sub { return 0 };
    stderr_like { $tz->get_ok('/')->status_is(200) }
    sub { $tz->app->log->level eq 'info' ? qr/rps":"\?\?"/ : qr/^$/ }
      ->(), "access log with unknown rps caught ($level)";
  }
};

subtest 'Config override' => sub {
  local $ENV{DASHBOARD_CONF_OVERRIDE} = '{"obs":{"url":"https://override.suse.de"}}';
  my $t = Test::Mojo->new(Dashboard => $config);
  is $t->app->config->{obs}{url}, 'https://override.suse.de', 'config overridden via DASHBOARD_CONF_OVERRIDE';
};

subtest 'openqaNotGroupGlob config override' => sub {
  local $ENV{DASHBOARD_CONF_OVERRIDE} = '{"openqa":{"url":"https://openqa.suse.de","not_group_glob":"*Custom*"}}';
  my $t = Test::Mojo->new(Dashboard => $config);
  stderr_like {
    $t->get_ok('/app-config')->status_is(200)->json_is('/openqaNotGroupGlob', '*Custom*');
  }
  $access_log->(), 'access log caught';
};

subtest 'Custom config file' => sub {
  local $ENV{DASHBOARD_CONF} = 'dashboard.yml';
  my $t = Test::Mojo->new(Dashboard => $config);
  is $t->app->config->{obs}{url}, 'https://build.suse.de', 'config loaded from DASHBOARD_CONF';
};

subtest 'App config endpoint' => sub {
  my $t = Test::Mojo->new(Dashboard => $config);
  stderr_like {
    $t->get_ok('/app-config')
      ->status_is(200)
      ->json_has('/bootId')
      ->json_is('/openqaUrl',          'https://openqa.suse.de/tests/overview')
      ->json_is('/openqaNotGroupGlob', '*Devel*,*Test*')
      ->json_is('/obsUrl',             'https://build.suse.de')
      ->json_is('/smeltUrl',           'https://smelt.suse.de')
      ->json_is('/defaultPriority',    Dashboard::DEFAULT_PRIORITY);
  }
  $access_log->(), 'access log caught';
};

subtest 'Migrate command' => sub {
  require Dashboard::Command::migrate;
  my $t = Test::Mojo->new(Dashboard => $config);
  subtest 'when already migrated' => sub {
    my $migrate = Dashboard::Command::migrate->new(app => $t->app);
    is $migrate->description, 'Migrate the database to latest version', 'correct description';
    like $migrate->usage, qr/Usage: APPLICATION migrate/, 'correct usage';
    stdout_like { $migrate->run } qr/Nothing to do/, 'already migrated';
  };

  subtest 'actual migration (dropping schema and running again)' => sub {
    my $dashboard_test_mig = Dashboard::Test->new(online => $ENV{TEST_ONLINE}, schema => 'migrate_cmd_test');
    my $mig_config         = {%{$dashboard_test_mig->default_config}, auto_migrate => 0};
    my $t_mig              = Test::Mojo->new(Dashboard => $mig_config);
    $t_mig->app->pg->db->query('DROP TABLE IF EXISTS migrations');
    my $migrate_fresh = Dashboard::Command::migrate->new(app => $t_mig->app);
    stdout_like { $migrate_fresh->run } qr/Migrated from 0 to \d+/, 'migrated from fresh';
  };
};

subtest 'Vite asset helper' => sub {
  my $minimal_config = {%$config, secrets => ['test']};

  subtest 'development mode, no server, no manifest' => sub {
    local $ENV{MOJO_MODE}       = 'development';
    local $ENV{VITE_DEV_SERVER} = 0;
    my $t = Test::Mojo->new(Dashboard => $minimal_config);
    $t->app->home(Mojo::Home->new(File::Temp::tempdir(CLEANUP => 1)));

    my $output = $t->app->vite_asset('main.js');
    like $output, qr/localhost:5173/, 'fallback to dev server link in dev mode without manifest';
  };

  subtest 'development mode with server' => sub {
    local $ENV{MOJO_MODE}       = 'development';
    local $ENV{VITE_DEV_SERVER} = 1;
    my $t      = Test::Mojo->new(Dashboard => $minimal_config);
    my $output = $t->app->vite_asset('main.js');
    like $output, qr/localhost:5173/, 'dev server link used when VITE_DEV_SERVER is set';
  };

  subtest 'production mode, missing manifest' => sub {
    local $ENV{MOJO_MODE} = 'production';
    my $t = Test::Mojo->new(Dashboard => $minimal_config);
    $t->app->home(Mojo::Home->new(File::Temp::tempdir(CLEANUP => 1)));
    my $output = $t->app->vite_asset('main.js');
    like $output, qr/vite_asset: manifest not found/, 'manifest not found comment in production';
  };

  subtest 'production mode, missing entry' => sub {
    my $dir          = File::Temp::tempdir(CLEANUP => 1);
    my $manifest_dir = Mojo::File->new($dir)->child('public', 'asset', '.vite');
    $manifest_dir->make_path;
    $manifest_dir->child('manifest.json')->spurt('{"main.js": {"file": "main.123.js"}}');

    local $ENV{MOJO_MODE} = 'production';
    my $t = Test::Mojo->new(Dashboard => $minimal_config);
    $t->app->home(Mojo::Home->new($dir));

    my $output = $t->app->vite_asset('missing.js');
    like $output, qr/vite_asset: entry missing.js not found/, 'entry not found comment';

    $output = $t->app->vite_asset('main.js');
    like $output,   qr/main.123.js/,           'correct asset link from manifest';
    unlike $output, qr/link rel="stylesheet"/, 'no CSS link if not present in manifest';
  };

  subtest 'production mode with CSS' => sub {
    my $dir          = File::Temp::tempdir(CLEANUP => 1);
    my $manifest_dir = Mojo::File->new($dir)->child('public', 'asset', '.vite');
    $manifest_dir->make_path;
    $manifest_dir->child('manifest.json')->spurt('{"main.js": {"file": "main.123.js", "css": ["main.456.css"]}}');

    local $ENV{MOJO_MODE} = 'production';
    my $t = Test::Mojo->new(Dashboard => $minimal_config);
    $t->app->home(Mojo::Home->new($dir));

    my $output = $t->app->vite_asset('main.js');
    like $output, qr/main.123.js/,  'correct JS link';
    like $output, qr/main.456.css/, 'correct CSS link';
  };
};

subtest 'Overview API with no jobs' => sub {
  my $dashboard_test_empty = Dashboard::Test->new(online => $ENV{TEST_ONLINE}, schema => 'dashboard_empty_api_test');
  my $app_empty            = Test::Mojo->new(Dashboard => $dashboard_test_empty->default_config)->app;
  $dashboard_test_empty->no_fixtures($app_empty);
  my $t = Test::Mojo->new($app_empty);

  stderr_like {
    $t->get_ok('/app/api/list')->status_is(200)->json_is('/last_updated', undef, 'last_updated is undef when no jobs');
  }
  $access_log->(), 'access log caught';

  $t->app->incidents->sync(
    [
      {
        number      => 211815,
        project     => 'SUSE:PI:211815',
        type        => 'increment',
        packages    => ['SLES-15-SP5'],
        channels    => [],
        rr_number   => 211815,
        inReview    => 1,
        inReviewQAM => 1,
        approved    => 0,
        emu         => 0,
        isActive    => 1,
        embargoed   => 0,
        priority    => 100,
      }
    ],
    ['increment']
  );
  stderr_like {
    $t->get_ok('/app/api/list')->status_is(200)->json_is('/incidents/0/type', 'increment');
  }
  $access_log->(), 'access log caught';
};

{

  package MockError;    # uncoverable statement
  sub new     { bless {message => 'foo', path => '/bar'}, shift }
  sub message { shift->{message} }
  sub path    { shift->{path} }
}

subtest 'Blocked status' => sub {
  my $dashboard_test_blocked = Dashboard::Test->new(online => $ENV{TEST_ONLINE}, schema => 'dashboard_blocked_test');
  my $app_blocked            = Test::Mojo->new(Dashboard => $dashboard_test_blocked->default_config)->app;
  $dashboard_test_blocked->no_fixtures($app_blocked);
  my $t = Test::Mojo->new($app_blocked);

  # Insert an incident that should appear in /blocked
  $t->app->pg->db->query(
    'INSERT INTO incidents (number, project, type, packages, active, approved, review_qam, rr_number, review)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)', 12345, 'SUSE:Maintenance:12345', 'smelt', ['pkg1'], 1, 0, 1, 100, 1
  );

  stderr_like {
    $t->get_ok('/app/api/blocked')
      ->status_is(200)
      ->json_has('/blocked/0/incident/isActive',    'has isActive')
      ->json_has('/blocked/0/incident/inReview',    'has inReview')
      ->json_has('/blocked/0/incident/inReviewQAM', 'has inReviewQAM')
      ->json_is('/blocked/0/incident/isActive',    1)
      ->json_is('/blocked/0/incident/inReview',    1)
      ->json_is('/blocked/0/incident/inReviewQAM', 1);
  }
  $access_log->(), 'access log caught';

  subtest 'coverage for Dashboard.pm helper/hooks' => sub {
    $t->app->log->level('warn');
    $t->get_ok('/api/incidents/abc' => {Authorization => 'Token test_token'})->status_is(400);
    $t->app->routes->get('/test_400_no_json' => sub ($c) { $c->render(text => 'error', status => 400) });
    $t->get_ok('/test_400_no_json')->status_is(400);
    is $t->app->openapi->build_response_body([]), '[]', 'handles non-hash data';
    is $t->app->openapi->build_response_body({}), '{}', 'handles hash without errors';

    # Coverage for blessed object with path
    is $t->app->openapi->build_response_body({errors => [MockError->new]}),
      '{"error":"Validation failed","errors":[{"message":"foo","path":"\/bar"}]}', 'handles blessed error with path';

    # Coverage for string error without path
    is $t->app->openapi->build_response_body({errors => ['plain string error']}),
      '{"error":"Validation failed","errors":[{"message":"plain string error","path":""}]}', 'handles string error';

    # Coverage for plain {message, path} hashes reported by Mojolicious::Plugin::OpenAPI
    is $t->app->openapi->build_response_body({errors => [{message => 'baz', path => '/qux'}]}),
      '{"error":"Validation failed","errors":[{"message":"baz","path":"\/qux"}]}', 'handles plain hash error';
    is $t->app->openapi->build_response_body({errors => [{}]}),
      '{"error":"Validation failed","errors":[{"message":"Unknown error","path":""}]}',
      'handles plain hash error without message and path';

    is $t->app->openapi->build_response_body({errors => [MockError->new], status => 404}),
      '{"error":"Resource not found"}', 'hides details of 404 errors';
    is $t->app->openapi->build_response_body({errors => [{message => 'secret', path => '/'}], status => 500}),
      '{"error":"Internal Server Error"}', 'hides details of 5xx errors';
    is $t->app->openapi->build_response_body({errors => ['secret'], status => 503}),
      '{"error":"Internal Server Error"}', 'hides details of other 5xx errors';

    is $t->app->incidents->blocked_cache_ttl, 10, 'default blocked_cache_ttl is 10';
    my $app_custom
      = Test::Mojo->new(Dashboard => {%{$dashboard_test_blocked->default_config}, blocked_cache_ttl => 5})->app;
    is $app_custom->incidents->blocked_cache_ttl, 5, 'custom blocked_cache_ttl is applied from configuration';
  };
};

done_testing();
