# Copyright SUSE LLC
# SPDX-License-Identifier: GPL-2.0-or-later

use Mojo::Base -strict, -signatures;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test::More;
use Test::Mojo;
use Test::Warnings ':report_warnings';
use Dashboard::Test;
use Mojo::JSON qw(true false);

if (!$ENV{TEST_ONLINE}) {    # uncoverable branch true
  plan skip_all => 'set TEST_ONLINE to enable this test';    # uncoverable statement
}

my $dashboard_test = Dashboard::Test->new(online => $ENV{TEST_ONLINE}, schema => 'models_test');
my $config         = $dashboard_test->default_config;
my $t              = Test::Mojo->new(Dashboard => $config);
$dashboard_test->minimal_fixtures($t->app);

my $sequence_value = sub ($name) { $t->app->pg->db->query("SELECT last_value FROM ${name}_id_seq")->array->[0] };

subtest 'Dashboard::Model::Incidents' => sub {
  my $incidents     = $t->app->incidents;
  my $mock_incident = {
    number      => 16860,
    project     => 'SUSE:Maintenance:16860',
    type        => 'smelt',
    packages    => ['pkg1'],
    channels    => ['Test'],
    rr_number   => undef,
    inReview    => true,
    inReviewQAM => true,
    approved    => false,
    emu         => true,
    isActive    => true,
    embargoed   => false,
    priority    => 123,
  };

  subtest 'ids_for and key_for_id' => sub {
    is $incidents->ids_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'})->[0], 1,
      'correct id for 16860';
    is_deeply $incidents->key_for_id(1), {number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'},
      'correct key for id 1';
    is_deeply $incidents->ids_for({number => 99999, project => 'SUSE:Maintenance:99999', type => 'smelt'}), [],
      'empty for non-existent number';
    is $incidents->key_for_id(99999), undef, 'undef for non-existent id';
  };

  subtest 'name' => sub {
    my $inc = $incidents->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'});
    is $incidents->name($inc),              '16860:perl-Mojolicious', 'correct name for 16860';
    is $incidents->name({number => 99999}), '99999:unknown',          'correct name for unknown incident';
  };

  subtest 'job filtering' => sub {
    my $dashboard_test_filter = Dashboard::Test->new(online => $ENV{TEST_ONLINE}, schema => 'models_filter_test');
    my $app_filter            = Test::Mojo->new(Dashboard => $dashboard_test_filter->default_config)->app;
    $dashboard_test_filter->no_fixtures($app_filter);

    my $incs     = $app_filter->incidents;
    my $settings = $app_filter->settings;
    my $jobs     = $app_filter->jobs;

    $incs->sync(
      [
        {
          number   => 1001,
          project  => 'P1001',
          type     => 'smelt',
          packages => ['pkg1'],
          channels => ['Test'],
          isActive => 1
        },
        {
          number   => 1002,
          project  => 'P1002',
          type     => 'smelt',
          packages => ['pkg2'],
          channels => ['Test'],
          isActive => 1
        }
      ]
    );

    my $inc1001_id = $incs->ids_for({number => 1001, project => 'P1001', type => 'smelt'})->[0];
    my $inc1002_id = $incs->ids_for({number => 1002, project => 'P1002', type => 'smelt'})->[0];

    # Both incidents in the same update
    my $update_settings_id = $settings->add_update_settings(
      [$inc1001_id, $inc1002_id],
      {
        product  => 'Prod',
        arch     => 'x86_64',
        build    => '20260117-1',
        repohash => 'hash1',
        settings => {BUILD => '20260117-1'}
      }
    );

    # Job for 1001
    $jobs->add(
      {
        update_settings => $update_settings_id,
        name            => 'job_for_1001',
        job_group       => 'Group A',
        status          => 'failed',
        job_id          => 100101,
        group_id        => 100,
        distri          => 'd',
        flavor          => 'f',
        version         => 'v',
        arch            => 'x86_64',
        build           => ':1001:some-build'
      }
    );

    # Generic job
    $jobs->add(
      {
        update_settings => $update_settings_id,
        name            => 'generic_job',
        job_group       => 'Group A',
        status          => 'passed',
        job_id          => 100102,
        group_id        => 100,
        distri          => 'd',
        flavor          => 'f',
        version         => 'v',
        arch            => 'x86_64',
        build           => '20260117-1'
      }
    );

    # Obsolete job for 1001
    $jobs->add(
      {
        update_settings => $update_settings_id,
        name            => 'obsolete_job',
        job_group       => 'Group A',
        status          => 'failed',
        job_id          => 100103,
        group_id        => 100,
        distri          => 'd',
        flavor          => 'f',
        version         => 'v',
        arch            => 'x86_64',
        build           => ':1001:obsolete'
      }
    );
    $jobs->modify(100103, {obsolete => 1});

    my $res1001 = $incs->_update_openqa_jobs({id => $inc1001_id, number => 1001});
    is $res1001->{"100 f v"}{failed}, 1, 'Incident 1001 sees its failed job';
    is $res1001->{"100 f v"}{passed}, 1, 'Incident 1001 sees generic job';

    my $res1002 = $incs->_update_openqa_jobs({id => $inc1002_id, number => 1002});
    is $res1002->{"100 f v"}{failed}, undef, 'Incident 1002 does NOT see failed job of 1001';
    is $res1002->{"100 f v"}{passed}, 1,     'Incident 1002 sees generic job';

    # rr_number change
    $incs->update({%$mock_incident, number => 1001, project => 'P1001', rr_number => 100});
    is $incs->incident_for({number => 1001, project => 'P1001', type => 'smelt'})->{rr_number}, 100,
      'rr_number updated';
    $incs->update({%$mock_incident, number => 1001, project => 'P1001', rr_number => 200});
    is $incs->incident_for({number => 1001, project => 'P1001', type => 'smelt'})->{rr_number}, 200,
      'rr_number changed again';

    # Map undef
    is $incs->_map(undef), undef, '_map returns undef for undef input';

    # Sync without types
    $incs->sync([$mock_incident]);
    ok $incs->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'}),
      'sync works without types';

    # Sync WITH types
    $incs->sync([{%$mock_incident, number => 1001, project => 'P1001', type => 'ibs'}], ['ibs', 'obs']);
    is $incs->incident_for({number => 1001, project => 'P1001', type => 'ibs'})->{type}, 'ibs', 'sync works with types';

    # Channel removal
    $incs->update({%$mock_incident, number => 16860, channels => ['Test', 'NewChannel']});
    is scalar(@{$incs->find({number => 16860})->[0]{channels}}), 2, 'channels added';
    $incs->update({%$mock_incident, number => 16860, channels => ['Test']});
    is scalar(@{$incs->find({number => 16860})->[0]{channels}}), 1, 'channel removed';

    # Missing optional fields
    $incs->update({%$mock_incident, number => 16860, scminfo => undef, url => undef});
    my $inc = $incs->find({number => 16860})->[0];
    is $inc->{scminfo}, '', 'scminfo default';
    is $inc->{url},     '', 'url default';

    # Providing optional fields
    $incs->update({%$mock_incident, number => 16860, scminfo => 'git://foo', url => 'https://bar'});
    $inc = $incs->find({number => 16860})->[0];
    is $inc->{scminfo}, 'git://foo',   'scminfo provided';
    is $inc->{url},     'https://bar', 'url provided';

    # rr_number NOT changed
    $incs->update({%$mock_incident, number => 16860, rr_number => 100});
    $incs->update({%$mock_incident, number => 16860, rr_number => 100});
    is $incs->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'})->{rr_number}, 100,
      'rr_number unchanged';

    # rr_number undef
    $incs->update({%$mock_incident, number => 16860, rr_number => undef});
    is $incs->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'})->{rr_number},
      undef, 'rr_number undef works';

    $incs->update_rejection_reason(
      $incs->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'})->{id},
      'Needs investigation');
    is $incs->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'})->{rejection_reason},
      'Needs investigation', 'rejection reason was updated';
    is $incs->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'})->{rr_number},
      undef, 'rr_number undef works';
  };

  subtest 'repeated updates do not advance id sequences' => sub {
    my $incs      = $t->app->incidents;
    my $unchanged = {%$mock_incident, number => 16860, channels => ['Test', 'NewChannel']};
    $incs->update($unchanged);
    my %before = map { $_ => $sequence_value->($_) } qw(incidents channels incident_channels);
    $incs->update($unchanged);
    is $sequence_value->($_), $before{$_}, "$_ id sequence unchanged on repeated update" for sort keys %before;
    $incs->update({%$mock_incident, number => 16860, channels => ['Test']});
  };

  subtest 'git sync only deactivates incidents of projects in the batch' => sub {
    my $dashboard_test_git = Dashboard::Test->new(online => $ENV{TEST_ONLINE}, schema => 'models_git_sync_test');
    my $app_git            = Test::Mojo->new(Dashboard => $dashboard_test_git->default_config)->app;
    $dashboard_test_git->no_fixtures($app_git);
    my $incs = $app_git->incidents;

    my $incident = sub ($number, $project, $type) {
      return {
        number      => $number,
        project     => $project,
        type        => $type,
        packages    => ['pkg1'],
        channels    => ['Test'],
        rr_number   => undef,
        inReview    => true,
        inReviewQAM => true,
        approved    => false,
        emu         => false,
        isActive    => true,
        embargoed   => false,
        priority    => undef
      };
    };

    $incs->sync(
      [
        $incident->(30001, 'P1', 'git'),
        $incident->(30002, 'P1', 'git'),
        $incident->(30003, 'P2', 'git'),
        $incident->(30004, 'P3', 'smelt')
      ],
      ['git', 'smelt']
    );

    # Now only 30001 is synced for P1: 30002 dropped out of that project's batch,
    # while P2's git incident and the smelt incident are outside the git scope.
    $incs->sync([$incident->(30001, 'P1', 'git')], ['git']);

    my $active = sub ($number, $project, $type) {
      return $incs->incident_for({number => $number, project => $project, type => $type})->{isActive};
    };
    ok $active->(30001,  'P1', 'git'),   'synced git incident stays active';
    ok !$active->(30002, 'P1', 'git'),   'git incident that dropped out of the batch is deactivated';
    ok $active->(30003,  'P2', 'git'),   'git incident of another project is left alone';
    ok $active->(30004,  'P3', 'smelt'), 'incident of another type is left alone';
  };

  subtest 'sync removes settings and jobs of closed increments' => sub {
    my $dashboard_test_increment
      = Dashboard::Test->new(online => $ENV{TEST_ONLINE}, schema => 'models_increment_cleanup_test');
    my $app_increment = Test::Mojo->new(Dashboard => $dashboard_test_increment->default_config)->app;
    $dashboard_test_increment->no_fixtures($app_increment);
    my $incs     = $app_increment->incidents;
    my $settings = $app_increment->settings;
    my $jobs     = $app_increment->jobs;

    my $incident = sub ($number, $type, $is_active = 1) {
      return {
        number      => $number,
        project     => "SUSE:PI:$number",
        type        => $type,
        packages    => ["$type-$number"],
        channels    => [],
        rr_number   => $number,
        inReview    => true,
        inReviewQAM => true,
        approved    => false,
        emu         => false,
        isActive    => $is_active,
        embargoed   => false,
        priority    => 0
      };
    };
    my $incident_id = sub ($number, $type) {
      return $incs->incident_for({number => $number, project => "SUSE:PI:$number", type => $type})->{id};
    };
    my $add_job = sub ($incident_settings, $job_id, $name = 'job@64bit') {
      $jobs->add(
        {
          incident_settings => $incident_settings,
          name              => $name,
          job_group         => 'Maintenance: SLE 15 SP5 Incidents',
          status            => 'failed',
          job_id            => $job_id,
          group_id          => 123,
          distri            => 'sle',
          flavor            => 'Online',
          version           => '15-SP5',
          arch              => 'x86_64',
          build             => '20261229-1'
        }
      );
    };
    my $settings_for = sub ($incident_id) {
      return $settings->add_incident_settings(
        $incident_id,
        {
          version       => '15-SP5',
          flavor        => 'Online',
          arch          => 'x86_64',
          withAggregate => false,
          settings      => {BUILD => '20261229-1'}
        }
      );
    };

    $incs->sync([$incident->(40001, 'smelt'), $incident->(40002, 'smelt', 0)], ['smelt']);

    my $smelt_inactive_id  = $incident_id->(40002, 'smelt');
    my $smelt_inactive_set = $settings_for->($smelt_inactive_id);
    $add_job->($smelt_inactive_set, 400002, 'smelt-job@64bit');

    $incs->sync([$incident->(50001, 'increment'), $incident->(50002, 'increment')], ['increment']);

    my $closed_id  = $incident_id->(50001, 'increment');
    my $kept_id    = $incident_id->(50002, 'increment');
    my $closed_set = $settings_for->($closed_id);
    my $kept_set   = $settings_for->($kept_id);
    $add_job->($closed_set, 500001);
    $add_job->($kept_set, 500002, 'kept-job@64bit');
    $settings->add_update_settings([$closed_id],
      {product => 'PI', arch => 'x86_64', build => '20261229-1', repohash => 'h', settings => {}});

    $incs->sync([$incident->(50002, 'increment')], ['increment']);

    my $count = sub ($sql, @args) {
      return $app_increment->pg->db->query($sql, @args)->array->[0];
    };
    is $count->('SELECT COUNT(*) FROM incident_openqa_settings WHERE incident = ?', $closed_id), 0,
      'closed increment settings are removed';
    is $count->('SELECT COUNT(*) FROM openqa_jobs WHERE job_id = ?', 500001), 0, 'closed increment jobs are removed';
    is $count->('SELECT COUNT(*) FROM incident_in_update WHERE incident = ?', $closed_id), 0,
      'closed increment update links are removed';
    is $count->('SELECT COUNT(*) FROM incident_openqa_settings WHERE incident = ?', $kept_id), 1,
      'open increment settings are kept';
    is $count->('SELECT COUNT(*) FROM openqa_jobs WHERE job_id = ?', 500002), 1, 'open increment jobs are kept';
    is $count->('SELECT COUNT(*) FROM incident_openqa_settings WHERE incident = ?', $smelt_inactive_id), 1,
      'inactive non-increment settings are kept';
    is $count->('SELECT COUNT(*) FROM openqa_jobs WHERE job_id = ?', 400002), 1, 'inactive non-increment jobs are kept';

    $incs->sync([$incident->(50003, 'increment')], ['increment']);
    my $new_id  = $incident_id->(50003, 'increment');
    my $new_set = $settings_for->($new_id);
    $add_job->($new_set, 500003);

    my $new_jobs = $incs->_incident_openqa_jobs(
      $incs->incident_for({number => 50003, project => 'SUSE:PI:50003', type => 'increment'}));
    is $new_jobs->{123}{failed}, 1, 'new request with the same build shows its jobs';
  };

  subtest 'incident linkinfo carries job distri and all counted builds' => sub {
    my $dashboard_test_linkinfo = Dashboard::Test->new(online => $ENV{TEST_ONLINE}, schema => 'models_linkinfo_test');
    my $app_linkinfo            = Test::Mojo->new(Dashboard => $dashboard_test_linkinfo->default_config)->app;
    $dashboard_test_linkinfo->no_fixtures($app_linkinfo);
    my $incs     = $app_linkinfo->incidents;
    my $settings = $app_linkinfo->settings;
    my $jobs     = $app_linkinfo->jobs;

    $incs->sync(
      [
        {
          number      => 211815,
          project     => 'SUSE:PI:211815',
          type        => 'increment',
          packages    => ['SLES-16'],
          channels    => [],
          rr_number   => 211815,
          inReview    => true,
          inReviewQAM => true,
          approved    => false,
          emu         => false,
          isActive    => true,
          embargoed   => false,
          priority    => 100
        }
      ],
      ['increment']
    );
    my $inc = $incs->incident_for({number => 211815, project => 'SUSE:PI:211815', type => 'increment'});
    my $sid = $settings->add_incident_settings(
      $inc->{id},
      {
        version       => '16',
        flavor        => 'Online',
        arch          => 'x86_64',
        withAggregate => false,
        settings      => {BUILD => 'ignored-settings-build'}
      }
    );

    my $add_job = sub ($job_id, $build, $name) {
      $jobs->add(
        {
          incident_settings => $sid,
          name              => $name,
          job_group         => 'Maintenance: SLES 16 Micro',
          status            => 'failed',
          job_id            => $job_id,
          group_id          => 123,
          distri            => 'microos',
          flavor            => 'Online',
          version           => '16',
          arch              => 'x86_64',
          build             => $build
        }
      );
    };
    $add_job->(700001, '20261229-1', 'job-1');
    $add_job->(700002, '20261229-2', 'job-2');

    my $res = $incs->_incident_openqa_jobs($inc);
    is $res->{123}{linkinfo}{distri}, 'microos', 'linkinfo uses the jobs distri';
    is_deeply $res->{123}{linkinfo}{build}, ['20261229-1', '20261229-2'], 'linkinfo lists every counted build';
    is_deeply $incs->build_info($inc), {distri => 'microos', builds => ['20261229-1', '20261229-2']},
      'build_info lists distri and every counted build';

    my $single_inc
      = $t->app->incidents->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'});
    my $single_res = $t->app->incidents->_incident_openqa_jobs($single_inc);
    is $single_res->{282}{linkinfo}{build}, ':16860:perl-Mojolicious', 'single-build linkinfo keeps the scalar build';
  };

  subtest '_incident_openqa_jobs branch coverage' => sub {
    my $incs     = $t->app->incidents;
    my $settings = $t->app->settings;
    my $jobs     = $t->app->jobs;
    my $inc      = $incs->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'});

    # Add another job with same group_id (282)
    $jobs->add(
      {
        incident_settings => 1,
        name              => 'another-job',
        job_group         => 'Maintenance: SLE 12 SP5 Incidents',
        status            => 'passed',
        job_id            => 999001,
        group_id          => 282,
        distri            => 'd',
        flavor            => 'f',
        version           => 'v',
        arch              => 'a',
        build             => 'b'
      }
    );
    ok $incs->_incident_openqa_jobs($inc), 'works with multiple jobs in same group';
  };

  subtest 'acceptable_for remarks are reported as "accepted", not "passed"' => sub {
    my $incs = $t->app->incidents;

    # Fixture: group 55 has one job failed+remarked "acceptable_for" for 16860 and one job genuinely passed
    my $inc_16860     = $incs->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'});
    my $res_16860     = $incs->_incident_openqa_jobs($inc_16860);
    my $upd_res_16860 = $incs->_update_openqa_jobs($inc_16860);
    is $res_16860->{55}{accepted}, 1,     'remarked job counts as accepted for incident 16860';
    is $res_16860->{55}{passed},   1,     'genuinely passing job still counts as passed';
    is $res_16860->{55}{failed},   undef, 'remarked job is no longer counted as failed';
    is $upd_res_16860->{'55 Server-DVD-Incidents 12-SP6'}{accepted}, 1,
      'update jobs see the same remarked job as accepted';

    # The remark is scoped to 16860 only, so 29722 (sharing the same job) must still see the genuine failure
    my $inc_29722 = $incs->incident_for({number => 29722, project => 'SUSE:Maintenance:29722 ', type => 'smelt'});
    my $res_29722 = $incs->_update_openqa_jobs($inc_29722);
    is $res_29722->{'55 Server-DVD-Incidents 12-SP6'}{failed}, 1, 'incident 29722 still sees the real failure';
    is $res_29722->{'55 Server-DVD-Incidents 12-SP6'}{accepted}, undef,
      'incident 29722 has no remark so nothing is accepted';
  };

  subtest 'repos extra branch coverage' => sub {
    my $incs     = $t->app->incidents;
    my $settings = $t->app->settings;

    # Add a repo with jobs but NO incidents
    my $sid = $settings->add_update_settings([],
      {product => 'NoIncsProduct', arch => 'x86_64', build => '456', repohash => 'h', settings => {}});
    $t->app->jobs->add(
      {
        update_settings => $sid,
        name            => 'n-job',
        job_group       => 'G',
        status          => 'passed',
        job_id          => 999002,
        group_id        => 1,
        distri          => 'd',
        flavor          => 'f',
        version         => 'v',
        arch            => 'a',
        build           => 'b'
      }
    );
    ok $incs->repos, 'repos works even with a repo having no incidents';
  };

  subtest 'openqa_summary_only_aggregates branch coverage' => sub {
    my $incs     = $t->app->incidents;
    my $settings = $t->app->settings;
    my $inc      = $incs->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'});

    # Add another update for 16860 with an existing build number (20201107-1)
    $settings->add_update_settings([$inc->{id}],
      {product => 'ExtraProd', arch => 'x86_64', build => '20201107-1', repohash => 'h2', settings => {}});

    ok $incs->openqa_summary_only_aggregates($inc),
      'works for incident with multiple aggregate jobs sharing same build';
  };

  subtest 'repos branch coverage' => sub {
    my $incs     = $t->app->incidents;
    my $settings = $t->app->settings;

    # Add a repo (update settings) with NO jobs
    $settings->add_update_settings([1],
      {product => 'NoJobsProduct', arch => 'x86_64', build => '123', repohash => 'h', settings => {}});
    ok $incs->repos, 'repos works even with a repo having no jobs';
  };

  subtest 'channels_for_incident' => sub {
    my $incs = $t->app->incidents;
    my $inc  = $incs->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'});
    is scalar(@{$incs->channels_for_incident($inc->{id})}), 1, 'returns channels for existing incident';
  };

  subtest 'batch openqa job queries' => sub {
    my $incs = $t->app->incidents;
    is_deeply $incs->_incident_openqa_jobs([]), {}, 'batch incident openqa jobs returns empty hash for empty list';
    is_deeply $incs->_update_openqa_jobs([]),   {}, 'batch update openqa jobs returns empty hash for empty list';
    is_deeply $incs->_incident_openqa_jobs({}), {}, 'single incident openqa jobs returns empty hash for empty incident';
    is_deeply $incs->_update_openqa_jobs({}),   {}, 'single update openqa jobs returns empty hash for empty incident';
    is_deeply $incs->_incident_openqa_jobs({id => 99999, number => 99999}), {},
      'single incident with no jobs returns empty hash';
    is_deeply $incs->_update_openqa_jobs({id => 99999, number => 99999}), {},
      'single update with no jobs returns empty hash';

    my $jobs = $t->app->jobs;
    my $inc  = $incs->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'});
    $jobs->add(
      {
        incident_settings => 1,
        name              => 'obsolete-group-job',
        job_group         => 'Maintenance: Obsolete Group Incidents',
        status            => 'failed',
        job_id            => 999901,
        group_id          => 7777,
        distri            => 'd',
        flavor            => 'f',
        version           => 'v',
        arch              => 'a',
        build             => 'b'
      }
    );
    $jobs->modify(999901, {obsolete => 1});
    my $batch_res = $incs->_incident_openqa_jobs([$inc]);
    is $batch_res->{$inc->{id}}{7777}, undef, 'obsolete jobs are excluded from batch incident results';
  };

  subtest 'blocked caching and invalidation' => sub {
    my $incs = $t->app->incidents;
    $incs->clear_blocked_cache;
    is $incs->{_blocked_cache}, undef, 'cache is undef after clearing';

    my $first_res = $incs->blocked;
    ok scalar(@$first_res),     'blocked returns active blocked incidents';
    ok $incs->{_blocked_cache}, 'blocked caches result on first call';

    my $cached_res = $incs->blocked;
    is $cached_res, $first_res, 'blocked returns exact memoized array ref on subsequent call within TTL';

    $incs->clear_blocked_cache;
    is $incs->{_blocked_cache}, undef, 'clear_blocked_cache removes cached response';

    $incs->blocked;
    $incs->update({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt', packages => ['pkg1']});
    is $incs->{_blocked_cache}, undef, 'update invalidates blocked cache';

    $incs->blocked;
    $incs->sync(
      [{number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt', packages => ['pkg1'], isActive => 1}]);
    is $incs->{_blocked_cache}, undef, 'sync invalidates blocked cache';

    $incs->blocked;
    $incs->update_rejection_reason(
      $incs->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'})->{id},
      'Needs investigation');
    is $incs->{_blocked_cache}, undef, 'update_rejection_reason invalidates blocked cache';
    is $incs->incident_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'})->{rejection_reason},
      'Needs investigation', 'rejection reason was updated';

    $incs->clear_blocked_cache;
    $incs->blocked_cache_ttl(0);
    my $no_cache_res = $incs->blocked;
    ok scalar(@$no_cache_res), 'blocked succeeds with blocked_cache_ttl disabled';
    is $incs->{_blocked_cache}, undef, 'blocked does not memoize when blocked_cache_ttl is zero';

    my $empty_test = Dashboard::Test->new(online => $ENV{TEST_ONLINE}, schema => 'models_empty_blocked_test');
    my $empty_app  = Test::Mojo->new(Dashboard => $empty_test->default_config)->app;
    $empty_test->no_fixtures($empty_app);
    my $empty_incs = $empty_app->incidents;

    $empty_incs->blocked_cache_ttl(10);
    my $empty_res = $empty_incs->blocked;
    is_deeply $empty_res,                    [], 'blocked returns empty array ref when no active incidents exist';
    is_deeply $empty_incs->{_blocked_cache}, [], 'empty result is memoized when cache TTL is positive';
    my $empty_cached = $empty_incs->blocked;
    is $empty_cached, $empty_res, 'subsequent blocked call returns memoized empty result';

    $empty_incs->clear_blocked_cache;
    $empty_incs->blocked_cache_ttl(0);
    my $empty_uncached = $empty_incs->blocked;
    is_deeply $empty_uncached, [], 'blocked returns empty array ref when TTL is zero and no incidents exist';
    is $empty_incs->{_blocked_cache}, undef, 'empty result is not memoized when TTL is zero';

    $incs->blocked_cache_ttl(10);
  };
};

subtest 'Dashboard::Model::Jobs' => sub {
  my $jobs = $t->app->jobs;

  subtest '_normalize_result' => sub {

    # Internal method, but we can test it via a helper or by making it public/testing through update_result
    is Dashboard::Model::Jobs::_normalize_result('passed'),           'passed',  'passed stays passed';
    is Dashboard::Model::Jobs::_normalize_result('softfailed'),       'passed',  'softfailed becomes passed';
    is Dashboard::Model::Jobs::_normalize_result('none'),             'waiting', 'none becomes waiting';
    is Dashboard::Model::Jobs::_normalize_result('failed'),           'failed',  'failed stays failed';
    is Dashboard::Model::Jobs::_normalize_result('timeout_exceeded'), 'stopped', 'timeout_exceeded becomes stopped';
    is Dashboard::Model::Jobs::_normalize_result('user_cancelled'),   'stopped', 'user_cancelled becomes stopped';
    is Dashboard::Model::Jobs::_normalize_result('something_else'),   'failed',  'something_else becomes failed';
  };

  subtest 'latest_update with no jobs' => sub {
    my $dashboard_test_empty = Dashboard::Test->new(online => $ENV{TEST_ONLINE}, schema => 'models_empty_test');
    my $app_empty            = Test::Mojo->new(Dashboard => $dashboard_test_empty->default_config)->app;
    $dashboard_test_empty->no_fixtures($app_empty);
    is $app_empty->jobs->latest_update, undef, 'latest_update is undef when no jobs exist';
  };

  subtest 'update_result with non-existent job' => sub {
    ok !$jobs->update_result(9999999, 'passed'), 'update_result returns false for non-existent job';
  };

  subtest 'keep_schema' => sub {
    my $dashboard_test_keep
      = Dashboard::Test->new(online => $ENV{TEST_ONLINE}, schema => 'models_keep_test', keep_schema => 1);
    ok $dashboard_test_keep, 'Dashboard::Test->new with keep_schema works';
  };

  subtest 'build_info non-existent' => sub {
    is $t->app->incidents->build_info({id => 99999}), undef, 'returns undef for non-existent incident id in build_info';
  };
};

subtest 'Dashboard::Model::Settings' => sub {
  my $settings = $t->app->settings;

  subtest 'find_update_settings' => sub {
    my $id = $settings->add_update_settings([1],
      {product => 'FindProduct', arch => 'x86_64', build => 'FindBuild', repohash => 'h', settings => {S => 1}});
    is $settings->find_update_settings({product => 'FindProduct', arch => 'x86_64', build => 'FindBuild'})->[0]{id},
      $id, 'found correct id';
    is scalar(@{$settings->find_update_settings({product => 'None', arch => 'x86_64', build => 'FindBuild'})}), 0,
      'none for non-existent';
  };

  subtest 'get_update_settings' => sub {
    my $id = $settings->add_update_settings([1],
      {product => 'GetProduct', arch => 'x86_64', build => 'GetBuild', repohash => 'h', settings => {GET => 1}});
    my $res = $settings->get_update_settings(1);
    is $res->[0]{product},                               'GetProduct', 'correct product';
    is $res->[0]{settings}{GET},                         1,            'correct settings';
    is scalar(@{$settings->get_update_settings(99999)}), 0,            'none for non-existent id';
  };

  subtest 'existence checks' => sub {
    ok $settings->incident_settings_exist(1),      'incident settings 1 exists';
    ok !$settings->incident_settings_exist(99999), 'incident settings 99999 does not exist';
    ok $settings->update_settings_exist(1),        'update settings 1 exists';
    ok !$settings->update_settings_exist(99999),   'update settings 99999 does not exist';
  };

  subtest 'repeated upserts do not advance id sequences' => sub {
    my $incident_id
      = $t->app->incidents->ids_for({number => 16860, project => 'SUSE:Maintenance:16860', type => 'smelt'})->[0];
    my $incident_settings = {
      version       => '12-SP5',
      flavor        => 'Server-DVD-HA-Incidents-Install',
      arch          => 's390x',
      withAggregate => false,
      settings      => {DISTRI => 'sle'}
    };
    my $update_settings = {
      product  => 'RepeatedProduct',
      arch     => 's390x',
      build    => 'RepeatedBuild',
      repohash => 'h',
      settings => {S => 1}
    };

    my $incident_settings_id = $settings->add_incident_settings($incident_id, $incident_settings);
    my $update_settings_id   = $settings->add_update_settings([$incident_id], $update_settings);
    my %before
      = map { $_ => $sequence_value->($_) } qw(incident_openqa_settings update_openqa_settings incident_in_update);
    is $settings->add_incident_settings($incident_id, $incident_settings), $incident_settings_id,
      'repeated incident settings upsert reuses the id';
    is $settings->add_update_settings([$incident_id], $update_settings), $update_settings_id,
      'repeated update settings upsert reuses the id';
    is $sequence_value->($_), $before{$_}, "$_ id sequence unchanged on repeated upsert" for sort keys %before;
  };
};

subtest 'Dashboard::Model::Jobs' => sub {
  my $jobs = $t->app->jobs;

  subtest '_normalize_result' => sub {

    # Internal method, but we can test it via a helper or by making it public/testing through update_result
    is Dashboard::Model::Jobs::_normalize_result('passed'),           'passed',  'passed stays passed';
    is Dashboard::Model::Jobs::_normalize_result('softfailed'),       'passed',  'softfailed becomes passed';
    is Dashboard::Model::Jobs::_normalize_result('none'),             'waiting', 'none becomes waiting';
    is Dashboard::Model::Jobs::_normalize_result('failed'),           'failed',  'failed stays failed';
    is Dashboard::Model::Jobs::_normalize_result('timeout_exceeded'), 'stopped', 'timeout_exceeded becomes stopped';
    is Dashboard::Model::Jobs::_normalize_result('user_cancelled'),   'stopped', 'user_cancelled becomes stopped';
    is Dashboard::Model::Jobs::_normalize_result('something_else'),   'failed',  'something_else becomes failed';
  };

  subtest 'latest_update with no jobs' => sub {
    my $dashboard_test_empty = Dashboard::Test->new(online => $ENV{TEST_ONLINE}, schema => 'models_empty_test');
    my $app_empty            = Test::Mojo->new(Dashboard => $dashboard_test_empty->default_config)->app;
    $dashboard_test_empty->no_fixtures($app_empty);
    is $app_empty->jobs->latest_update, undef, 'latest_update is undef when no jobs exist';
  };

  subtest 'update_result with non-existent job' => sub {
    ok !$jobs->update_result(9999999, 'passed'), 'update_result returns false for non-existent job';
  };

  subtest 'remove_remarks when updating job_id' => sub {
    my $job_data = {
      incident_settings => 1,
      name              => 'rem-remarks-job',
      job_group         => 'G',
      status            => 'passed',
      job_id            => 888001,
      group_id          => 1,
      distri            => 'd',
      flavor            => 'f',
      version           => 'v',
      arch              => 'a',
      build             => 'b'
    };
    my $id = $jobs->add($job_data);
    $jobs->add_remark($id, 1, 'some remark');
    is scalar($jobs->remarks($id)->each), 1, 'remark added';

    # Update with DIFFERENT job_id should trigger remove_remarks
    $job_data->{job_id} = 888002;
    $jobs->add($job_data);
    is scalar($jobs->remarks($id)->each), 0, 'remark removed after job_id update';

    $jobs->add_remark($id, 1, 'kept remark');
    $jobs->modify(888002, {obsolete => 1});
    my ($stored) = grep { $_->{job_id} == 888002 } @{$jobs->get_incident_settings(1)};
    ok $stored->{obsolete}, 'get_incident_settings reports the obsolete flag';
    is $jobs->add({%$job_data, status => 'failed'}), $id, 're-posting a known job with the same job_id keeps its id';
    is scalar($jobs->remarks($id)->each),            1,   'remark kept when the job_id stays the same';
    is $jobs->get(888002)->{status},                 'failed', 'status updated on re-post';
    ok !$jobs->get(888002)->{obsolete}, 're-posting clears the obsolete flag';
  };

  subtest 'repeated remarks do not advance the id sequence' => sub {
    my $id = $jobs->add(
      {
        incident_settings => 1,
        name              => 'remark-sequence-job',
        job_group         => 'G',
        status            => 'passed',
        job_id            => 888003,
        group_id          => 1,
        distri            => 'd',
        flavor            => 'f',
        version           => 'v',
        arch              => 'a',
        build             => 'b'
      }
    );

    my $remark_id = $jobs->add_remark($id, 1, 'first');
    my $before    = $sequence_value->('job_remarks');
    is $jobs->add_remark($id, 1, 'second'), $remark_id, 'repeated remark for the same incident reuses the id';
    is $sequence_value->('job_remarks'),    $before,    'job_remarks id sequence unchanged on repeated remark';
    is $jobs->remarks($id)->first->{text},  'second',   'remark text updated in place';
  };

  subtest 'repeated job-wide remarks do not advance the id sequence' => sub {
    my $id = $jobs->add(
      {
        incident_settings => 1,
        name              => 'job-wide-remark-job',
        job_group         => 'G',
        status            => 'passed',
        job_id            => 888004,
        group_id          => 1,
        distri            => 'd',
        flavor            => 'f',
        version           => 'v',
        arch              => 'a',
        build             => 'b'
      }
    );

    my $remark_id = $jobs->add_remark($id, undef, 'first job-wide remark');
    my $before    = $sequence_value->('job_remarks');
    is $jobs->add_remark($id, undef, 'second job-wide remark'), $remark_id, 'repeated job-wide remark reuses the id';
    is $sequence_value->('job_remarks'), $before, 'job_remarks id sequence unchanged on repeated job-wide remark';
    my $remarks = $jobs->remarks($id);
    is scalar($remarks->each),         1,                        'job-wide remark not duplicated';
    is $remarks->first->{text},        'second job-wide remark', 'job-wide remark text updated in place';
    is $remarks->first->{incident_id}, undef,                    'job-wide remark keeps a NULL incident';
  };

  subtest 'get_update_settings' => sub {

    # Test the model method
    my $res = $jobs->get_update_settings(1);
    ok ref $res eq 'ARRAY', 'returns array ref';
  };
};

subtest 'Dashboard::Plugin::Helpers' => sub {
  subtest 'schema helper' => sub {
    my $schema = $t->app->schema('incident');
    ok $schema,                             'loaded incident schema from file';
    ok $t->app->schema({type => 'object'}), 'loaded schema from reference';
  };
};

done_testing();
