# Copyright SUSE LLC
# SPDX-License-Identifier: GPL-2.0-or-later

use Mojo::Base -strict, -signatures;

use Test::More;
use Test::MockModule;
use Dashboard::Pg;
use Mojo::Util qw(steady_time);

{

  package TestLog;    # uncoverable statement
  sub new   { bless {messages => []}, shift }
  sub error { push @{shift->{messages}}, @_ }
  sub info  { push @{shift->{messages}}, @_ }
}

if (!$ENV{TEST_ONLINE}) {    # uncoverable branch true
  plan skip_all => 'set TEST_ONLINE to enable this test';    # uncoverable statement
}

my (@delays, @callbacks, @removed);
my $ioloop = Test::MockModule->new('Mojo::IOLoop');
$ioloop->redefine(
  timer => sub {
    my ($loop, $delay, $cb) = @_;
    push @delays,    $delay;
    push @callbacks, $cb;
    return 'timer-' . @delays;
  }
);
$ioloop->redefine(
  remove => sub {
    my ($loop, $id) = @_;
    push @removed, $id;
  }
);

my $default_log = Dashboard::Pg->new($ENV{TEST_ONLINE});
isa_ok $default_log->log, 'Mojo::Log', 'default logger';

my $log = TestLog->new;
my $pg  = Dashboard::Pg->new($ENV{TEST_ONLINE})->log($log);

subtest 'Successful connection' => sub {
  my $db = $pg->db;
  isa_ok $db, 'Mojo::Pg::Database', 'db returns database handle';
  is $pg->db->query('SELECT 1')->array->[0], 1, 'query works';

  $pg->{connecting} = 1;
  isa_ok $pg->db, 'Mojo::Pg::Database', 'db re-enters while connecting';
  delete $pg->{connecting};

  is scalar(@{$log->{messages}}), 0, 'no log messages on successful connect';
};

subtest 'Failed connection backs off' => sub {
  my $bad_log = TestLog->new;
  my $bad     = Dashboard::Pg->new('postgresql://postgres:postgres@127.0.0.1:1/postgres')->log($bad_log);

  eval { $bad->db };
  like $@, qr/./, 'failed connection dies';
  is_deeply \@delays, [1], 'first retry timer scheduled after 1 second';
  like $bad_log->{messages}[0], qr/"type":"db_error"/, 'failure logged as db_error';
  like $bad_log->{messages}[0], qr/"delay":1/,         'failure logged with delay 1';

  eval { $bad->db };
  like $@, qr/^Database unavailable, next connection attempt in \d+s\n$/, 'fails fast while backoff is active';
  is_deeply \@delays, [1], 'no extra timer scheduled while backing off';

  eval { $bad->_connect };
  like $bad_log->{messages}[1], qr/"delay":2/, 'second failure doubles backoff';
  is_deeply \@delays, [1, 2], 'retry scheduled after 2 seconds';
  is scalar(@removed), 1, 'previous retry timer removed';

  my $retry = pop @callbacks;
  eval { $retry->() };
  is $@, '', 'timer retry failure is swallowed';
  like $bad_log->{messages}[2], qr/"delay":4/, 'timer retry doubles backoff';
  is_deeply \@delays, [1, 2, 4], 'retry scheduled after 4 seconds';
  is scalar(@removed), 1, 'no stale timer to remove during timer callback';

  $retry = pop @callbacks;
  eval { $retry->() };
  $retry = pop @callbacks;
  eval { $retry->() };
  $retry = pop @callbacks;
  eval { $retry->() };
  $retry = pop @callbacks;
  eval { $retry->() };
  is $delays[-1], 60, 'backoff capped at 60 seconds';
  $retry = pop @callbacks;
  eval { $retry->() };
  is $delays[-1], 60, 'backoff stays at 60 seconds';

  # Recover through the pending timer once the database is reachable again
  $bad->dsn($pg->dsn)
    ->username($pg->username)
    ->password($pg->password)
    ->options($pg->options)
    ->search_path($pg->search_path);
  $retry = pop @callbacks;
  eval { $retry->() };
  is $@, '', 'timer retry succeeds';
  like $bad_log->{messages}[-1], qr/"type":"db_connected"/, 'recovery logged';
  ok !exists $bad->{backoff},  'backoff cleared after recovery';
  ok !exists $bad->{retry_at}, 'retry time cleared after recovery';
  isa_ok $bad->db, 'Mojo::Pg::Database', 'db works after recovery';
};

subtest 'Expired backoff removes pending timer' => sub {
  $pg->{backoff}     = 1;
  $pg->{retry_at}    = steady_time - 1;
  $pg->{retry_timer} = 'stale-timer';

  isa_ok $pg->db, 'Mojo::Pg::Database', 'expired backoff allows reconnect';
  ok !exists $pg->{backoff},  'backoff cleared';
  ok !exists $pg->{retry_at}, 'retry time cleared';
  is $removed[-1], 'stale-timer', 'pending retry timer removed';
  like $log->{messages}[-1], qr/"type":"db_connected"/, 'recovery logged';
};

done_testing();
