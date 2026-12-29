use Mojo::Base -strict, -signatures;


use FindBin;
use lib "$FindBin::Bin/../lib";
use lib "$FindBin::Bin/../../lib";

use Mojo::Server::Daemon;
use Mojo::File qw(curfile);
use Test::Mojo;
use Dashboard::Test;

my $dashboard_test = Dashboard::Test->new(online => $ENV{TEST_ONLINE}, schema => $ENV{UI_TEST_SCHEMA} // 'js_ui_test');
my $daemon         = Mojo::Server::Daemon->new(listen => ['http://*?fd=3'], silent => 1);

my $app = Test::Mojo->new(Dashboard => $dashboard_test->default_config)->app;
$daemon->app($app);
$app->log->level('warn');

my $r = $app->routes;
$r->get(
  '/deactivate_incidents' => sub ($c) {
    $c->pg->db->query('UPDATE incidents SET active = false');
    $c->incidents->clear_blocked_cache;
    $c->render(text => 'ok');
  }
);

$r->get(
  '/obsolete_jobs' => sub ($c) {
    $c->pg->db->query('UPDATE openqa_jobs SET obsolete = true WHERE job_id = 4953194');
    $c->render(text => 'ok');
  }
);

$r->get(
  '/reject_incident' => sub ($c) {
    $c->incidents->update_rejection_reason(
      $c->incidents->ids_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'})->[0],
      'missing aggregates');
    $c->render(text => 'ok');
  }
);

$r->get(
  '/add_increment' => sub ($c) {
    my $incs = $c->incidents;
    $incs->sync(
      [
        {
          number      => 211815,
          project     => 'SUSE:PI:211815',
          type        => 'increment',
          packages    => ['SLES-16-Micro'],
          channels    => [],
          rr_number   => 211815,
          inReview    => 1,
          inReviewQAM => 1,
          approved    => 0,
          emu         => 0,
          isActive    => 1,
          embargoed   => 0,
          priority    => 600
        }
      ],
      ['increment']
    );
    my $inc = $incs->incident_for({number => 211815, project => 'SUSE:PI:211815', type => 'increment'});
    my $sid = $c->settings->add_incident_settings(
      $inc->{id},
      {
        version       => '16',
        flavor        => 'Online',
        arch          => 'x86_64',
        withAggregate => 0,
        settings      => {DISTRI => 'microos', VERSION => '16'}
      }
    );
    for my $job ([4954000, '20261229-1'], [4954001, '20261229-2']) {
      $c->jobs->add(
        {
          incident_settings => $sid,
          name              => "increment-$job->[1]\@64bit",
          job_group         => 'Maintenance: SLES 16 Micro',
          status            => 'failed',
          job_id            => $job->[0],
          group_id          => 999,
          distri            => 'microos',
          flavor            => 'Online',
          version           => '16',
          arch              => 'x86_64',
          build             => $job->[1]
        }
      );
    }
    $c->render(text => 'ok');
  }
);

$dashboard_test->minimal_fixtures($app);

$daemon->run;
