# Copyright SUSE LLC
# SPDX-License-Identifier: GPL-2.0-or-later

package Dashboard::Model::Incidents;
use Mojo::Base -base, -signatures;

has [qw(log pg)];
has blocked_cache_ttl => 10;

# Jobs remarked "acceptable_for" a given incident are reported as this synthetic status instead of their real
# openqa_jobs.status so /blocked can render them distinctly (orange) rather than as a genuine pass or failure.
# The ELSE branch is cast to text because openqa_jobs.status is the qa_status enum, which has no 'accepted' member.
use constant _ACCEPTABLE_FOR_STATUS_CASE_SQL => q{
  CASE
      WHEN jr.id IS NOT NULL
      THEN 'accepted'
      ELSE oj.status::text
  END AS incident_status
};

sub clear_blocked_cache ($self) {
  delete $self->{_blocked_cache};
  delete $self->{_blocked_cache_time};
  return $self;
}

sub blocked ($self) {
  my $now = time;
  if ($self->{_blocked_cache} && ($now - $self->{_blocked_cache_time} < $self->blocked_cache_ttl)) {
    return $self->{_blocked_cache};
  }

  my $incidents = $self->pg->db->query(
    "SELECT * FROM incidents
     WHERE active = TRUE AND approved = FALSE AND review_qam = TRUE AND (rr_number IS NOT NULL OR type = 'git')
     ORDER BY number"
  )->hashes->to_array;

  if (!@$incidents) {
    if ($self->blocked_cache_ttl > 0) {
      $self->{_blocked_cache_time} = $now;
      return $self->{_blocked_cache} = [];
    }
    return [];
  }

  $self->_map($_) for @$incidents;

  my $incident_jobs = $self->_incident_openqa_jobs($incidents);
  my $update_jobs   = $self->_update_openqa_jobs($incidents);

  my $result = [
    map {
      {
        incident         => $_,
        incident_results => $incident_jobs->{$_->{id}} // {},
        update_results   => $update_jobs->{$_->{id}}   // {}
      }
    } @$incidents
  ];

  if ($self->blocked_cache_ttl > 0) {
    $self->{_blocked_cache}      = $result;
    $self->{_blocked_cache_time} = $now;
  }

  return $result;
}

sub build_info ($self, $inc) {
  return undef
    unless my $row = $self->pg->db->query(
    'SELECT MIN(oj.distri) AS distri, ARRAY_AGG(DISTINCT oj.build ORDER BY oj.build) AS builds
     FROM incident_openqa_settings ios
     JOIN incidents i ON i.id = ios.incident
     JOIN openqa_jobs oj ON oj.incident_settings = ios.id
     WHERE ios.incident = ? AND oj.obsolete = false
       AND (oj.build !~ \':[0-9]+:\' OR oj.build ~ (\':\' || i.number || \':\'))
     HAVING COUNT(oj.id) > 0', $inc->{id}
    )->hash;
  return $row;
}

sub find ($self, $options = {}) {
  my $incidents = $self->pg->db->query(
    'SELECT number, project, packages, rr_number, review, review_qam, approved, emu, active, embargoed, priority, ARRAY_AGG(c.name) as channels,
            scminfo, url, type, rejection_reason
     FROM incidents i LEFT JOIN incident_channels ic ON ic.incident = i.id LEFT JOIN channels c ON ic.channel = c.id
     WHERE number = COALESCE(?, number) AND project = COALESCE(?, project) AND type = COALESCE(?, type)
       AND type != COALESCE(?, \'\') AND active = TRUE
     GROUP BY number, project, packages, rr_number, review, review_qam, approved, emu, active, embargoed, priority, scminfo, url, type, rejection_reason
     ORDER BY number, project, type', @{$options}{qw(number project type)}, $options->{exclude_type} // ''
  )->hashes->to_array;
  $self->_map($_) for @$incidents;

  return $incidents;
}

sub openqa_summary_only_aggregates ($self, $inc) {
  my $res = $self->pg->db->query(
    'SELECT uos.id, uos.build, uos.settings
     FROM update_openqa_settings uos
     JOIN incident_in_update iu ON uos.id = iu.settings
     WHERE iu.incident = ?', $inc->{id}
  )->expand->hashes;
  my %jobs;

  for my $settings (@$res) {
    $jobs{$settings->{build}} //= [];

    my $jobs_results = $self->pg->db->query(
      'SELECT arch,build,distri,flavor,group_id,job_group,job_id,name,status,version
       FROM openqa_jobs
       WHERE update_settings = ? AND obsolete = false
         AND (build !~ \':[0-9]+:\' OR build ~ (\':\' || ? || \':\'))
       ORDER BY job_id DESC', $settings->{id}, $inc->{number}
    )->hashes->to_array;
    push(@{$jobs{$settings->{build}}}, @$jobs_results);
  }
  return \%jobs;
}

sub openqa_summary_only_incident ($self, $inc) {
  my $res = $self->pg->db->query(
    'SELECT oj.status, count(oj.id)
     FROM incident_openqa_settings ios
     JOIN openqa_jobs oj ON oj.incident_settings = ios.id
     WHERE ios.incident = ? AND oj.obsolete = false
       AND (oj.build !~ \':[0-9]+:\' OR oj.build ~ (\':\' || ? || \':\'))
     GROUP BY oj.status', $inc->{id}, $inc->{number}
  )->hashes;
  return {map { $_->{status} => $_->{count} } $res->each};
}

# An incident is addressed by its full (number, project, type) key, so at most one row matches
sub incident_for ($self, $key) {
  my $incident = $self->pg->db->query('SELECT * FROM incidents WHERE number = ? AND project = ? AND type = ? LIMIT 1',
    @{$key}{qw(number project type)})->hash;
  return $self->_map($incident);
}

sub key_for_id ($self, $id) {
  return $self->pg->db->query('SELECT number, project, type FROM incidents WHERE id = ?', $id)->hash;
}

sub ids_for ($self, $key) {
  return $self->pg->db->query('SELECT id FROM incidents WHERE number = ? AND project = ? AND type = ?',
    @{$key}{qw(number project type)})->arrays->flatten->to_array;
}

sub name ($self, $inc) {
  my $number   = $inc->{number};
  my $packages = $inc->{packages} // [];
  my $package  = $packages->[0]   // 'unknown';
  return "$number:$package";
}

sub repos ($self) {
  my %titles;
  my $db  = $self->pg->db;
  my $res = $db->query('SELECT DISTINCT product, arch FROM update_openqa_settings ORDER BY product, arch')->hashes;
  for my $row ($res->each) {
    my $ids = $db->query(
      'SELECT id, build FROM update_openqa_settings
       WHERE product = ? AND arch = ? ORDER BY id DESC LIMIT 7', $row->{product}, $row->{arch}
    )->hashes;

    my $incidents;
    for my $id ($ids->each) {
      next unless my $example = $db->query(
        'SELECT group_id, distri, flavor, version FROM openqa_jobs
         WHERE update_settings = ? LIMIT 1', $id->{id}
      )->hash;

      # only calculate for the latest build
      $incidents ||= my $incs = $db->query(
        'SELECT i.number, i.project, i.type, i.id, i.packages FROM incidents i
           JOIN incident_in_update iu ON iu.incident = i.id
           WHERE settings = ? ORDER BY i.number, i.project, i.type', $id->{id}
      )->hashes->to_array;

      my %summary;
      my $jobs = $db->query(
        'SELECT status, COUNT(status) FROM openqa_jobs
         WHERE update_settings = ? GROUP BY status', $id->{id}
      )->hashes;
      for my $job ($jobs->each) {
        $summary{$job->{status}} = $job->{count};
      }
      $summary{linkinfo} = {
        distri  => $example->{distri},
        version => $example->{version},
        build   => $id->{build},
        groupid => $example->{group_id},
        arch    => $row->{arch},
        flavor  => $example->{flavor}
      };
      $summary{name} = $id->{build};

      my $title = "$example->{flavor}-$example->{version}-$row->{arch}";
      $titles{$title} ||= {summaries => [], incidents => $incidents};
      push(@{$titles{$title}{summaries}}, \%summary);
    }
  }

  return \%titles;
}

sub channels_for_incident ($self, $incident_id) {
  return $self->pg->db->query(
    'SELECT name FROM channels c JOIN incident_channels ic ON ic.channel = c.id WHERE ic.incident = ?', $incident_id)
    ->arrays->map(sub { $_->[0] })->to_array;
}

sub sync ($self, $incidents, $types = []) {
  push @$types, 'smelt' unless @$types;
  my $db = $self->pg->db;

  # Everything in scope is deactivated first and every incident in the batch is then written with its own isActive,
  # so incidents that dropped out of the batch end up inactive. Git incidents are only in scope for the projects
  # present in the batch, so syncing one repository leaves the PRs of other repositories alone.
  my @types = grep { $_ ne 'git' } @$types;
  my %git_projects;
  if (grep { $_ eq 'git' } @$types) {
    $git_projects{$_->{project}} = 1 for grep { $_->{type} eq 'git' } @$incidents;
  }

  my $tx = $db->begin;
  $db->query(
    q{UPDATE incidents SET active = FALSE
       WHERE active = TRUE AND (type = ANY(?) OR (type = 'git' AND project = ANY(?)))}, \@types, [keys %git_projects]
  );
  for my $incident (@$incidents) { $self->_update($db, $incident) }
  $db->query(
    q{DELETE FROM incident_in_update
       WHERE incident IN (SELECT id FROM incidents WHERE active = FALSE AND type = 'increment')}
  );
  $db->query(
    q{DELETE FROM incident_openqa_settings
       WHERE incident IN (SELECT id FROM incidents WHERE active = FALSE AND type = 'increment')}
  );
  $tx->commit;

  $self->clear_blocked_cache;
}

sub update ($self, $incident) {
  $self->clear_blocked_cache;
  my $db = $self->pg->db;
  my $tx = $db->begin;

  $self->_update($db, $incident);

  $tx->commit;
}

sub _group_nick ($group) {
  $group =~ s/ Incidents$//;
  $group =~ s/ Updates$//;
  $group =~ s/^Maintenance: //;
  return $group;
}

sub _incident_openqa_jobs ($self, $inc) {
  my $is_batch = ref $inc eq 'ARRAY';
  my @incs     = $is_batch ? @$inc : ($inc);
  my @ids      = grep {defined} map { $_->{id} } @incs;
  return {} unless @ids;

  my $db      = $self->pg->db;
  my $results = $db->query(
    "SELECT
         os.incident AS incident_id,
         oj.job_group,
         oj.group_id,
         " . _ACCEPTABLE_FOR_STATUS_CASE_SQL . ",
         COUNT(*) AS incident_status_job_count
     FROM
         incident_openqa_settings os
         JOIN incidents i ON i.id = os.incident
         JOIN openqa_jobs oj ON oj.incident_settings = os.id
         LEFT JOIN job_remarks jr ON jr.openqa_job_id = oj.id AND jr.incident_id = os.incident AND jr.text = 'acceptable_for'
     WHERE
         os.incident = ANY(?) AND oj.obsolete = false
         AND (oj.build !~ ':[0-9]+:' OR oj.build ~ (':' || i.number || ':'))
     GROUP BY
         os.incident,
         oj.job_group,
         oj.group_id,
         incident_status", \@ids
  )->hashes;
  my %ret;
  for my $result ($results->each) {
    my $inc_id = $result->{incident_id};
    my $id     = $result->{group_id};
    $ret{$inc_id}{$id} ||= {linkinfo => $result->{group_id}, name => _group_nick($result->{job_group})};
    $ret{$inc_id}{$id}{$result->{incident_status}} = $result->{incident_status_job_count};
  }

  my $settings_res = $db->query(
    'SELECT os.incident AS incident_id,
         oj.group_id,
         MIN(oj.distri) AS distri,
         ARRAY_AGG(DISTINCT oj.build ORDER BY oj.build) AS builds
     FROM openqa_jobs oj
     JOIN incident_openqa_settings os ON oj.incident_settings = os.id
     JOIN incidents i ON i.id = os.incident
     WHERE os.incident = ANY(?) AND oj.obsolete = false
       AND (oj.build !~ \':[0-9]+:\' OR oj.build ~ (\':\' || i.number || \':\'))
     GROUP BY os.incident, oj.group_id', \@ids
  )->hashes;

  for my $row ($settings_res->each) {
    my $inc_id = $row->{incident_id};
    my $id     = $row->{group_id};
    my $builds = $row->{builds};
    $ret{$inc_id}{$id}{linkinfo}
      = {distri => $row->{distri}, groupid => $id, build => @$builds == 1 ? $builds->[0] : $builds};
  }

  return $is_batch ? \%ret : ($ret{$inc->{id}} // {});
}

sub _update_openqa_jobs ($self, $inc) {
  my $is_batch = ref $inc eq 'ARRAY';
  my @incs     = $is_batch ? @$inc : ($inc);
  my @ids      = grep {defined} map { $_->{id} } @incs;
  return {} unless @ids;

  my $db      = $self->pg->db;
  my $results = $db->query(
    "SELECT
         iu.incident AS incident_id,
         oj.job_group,
         oj.group_id,
         us.build,
         oj.distri,
         oj.flavor,
         oj.arch,
         oj.version,
         " . _ACCEPTABLE_FOR_STATUS_CASE_SQL . ",
         COUNT(*) AS incident_status_job_count
     FROM incident_in_update iu
     JOIN incidents i ON i.id = iu.incident
     JOIN update_openqa_settings us ON us.id = iu.settings
     JOIN openqa_jobs oj ON oj.update_settings = us.id
     LEFT JOIN job_remarks jr ON jr.openqa_job_id = oj.id AND jr.incident_id = iu.incident AND jr.text = 'acceptable_for'
     WHERE
         iu.incident = ANY(?)
         AND oj.obsolete = false
         AND (oj.build !~ ':[0-9]+:' OR oj.build ~ (':' || i.number || ':'))
     GROUP BY
         iu.incident,
         oj.job_group,
         oj.group_id,
         us.build,
         oj.distri,
         oj.flavor,
         oj.arch,
         oj.version,
         incident_status", \@ids
  )->hashes;
  my %ret;
  for my $result ($results->each) {
    my $inc_id = $result->{incident_id};
    my $id     = "$result->{group_id} $result->{flavor} $result->{version}";
    $ret{$inc_id}{$id} ||= {
      linkinfo => {
        distri  => $result->{distri},
        groupid => $result->{group_id},
        flavor  => $result->{flavor},
        version => $result->{version}
      },
      name => _group_nick($result->{job_group})
    };
    $ret{$inc_id}{$id}{builds}{$result->{build}}{$result->{incident_status}} = $result->{incident_status_job_count};
  }

  for my $inc_id (keys %ret) {
    for my $id (keys %{$ret{$inc_id}}) {
      my $result = $ret{$inc_id}{$id};
      my $builds = delete $result->{builds};
      $result->{linkinfo}{build} = my $latest = (sort keys %$builds)[-1];
      my $build = $builds->{$latest};
      @{$result}{keys %$build} = values %$build;
    }
  }

  return $is_batch ? \%ret : ($ret{$inc->{id}} // {});
}

sub update_rejection_reason ($self, $id, $reason) {
  $self->clear_blocked_cache;
  $self->pg->db->query('UPDATE incidents SET rejection_reason = ? WHERE id = ?', $reason, $id);
}

sub _update ($self, $db, $incident) {
  my @key = ($incident->{number}, $incident->{project}, $incident->{type});

  # ON CONFLICT alone would call nextval() for every known incident and burn an id
  $db->query(
    'INSERT INTO incidents (number, project, type)
     SELECT ?, ?, ? WHERE NOT EXISTS (SELECT 1 FROM incidents WHERE number = ? AND project = ? AND type = ?)
     ON CONFLICT DO NOTHING', @key, @key
  );
  my $row = $db->query('SELECT id, rr_number FROM incidents WHERE number = ? AND project = ? AND type = ?', @key)->hash;
  my ($id, $rr_number) = ($row->{id}, $row->{rr_number} // 0);

  $db->query(
    'UPDATE incidents SET packages = ?, rr_number = ?, review = ?, review_qam = ?, approved = ?, emu = ?, active = ?,
       embargoed = ?, priority = ?, scminfo = ?, url = ? WHERE id = ?', $incident->{packages}, $incident->{rr_number},
    $incident->{inReview},  $incident->{inReviewQAM}, $incident->{approved}, $incident->{emu}, $incident->{isActive},
    $incident->{embargoed}, $incident->{priority},    $incident->{scminfo} // '', $incident->{url} // '', $id
  );

  # Remove old jobs after release request number changed (because incidents might be reused)
  if (defined $incident->{rr_number} && $rr_number ne '0' && $rr_number ne $incident->{rr_number}) {
    $self->_log(
      info => {
        incident => $incident->{number},
        project  => $incident->{project},
        old_rr   => $rr_number,
        new_rr   => $incident->{rr_number},
        type     => 'incident_rr_change',
        message  => 'Cleaning up old jobs after rr_number change'
      }
    );

    # Individual jobs
    $db->query('DELETE FROM incident_openqa_settings WHERE incident = ?', $id);

    # Aggregate jobs
    $db->query('DELETE FROM incident_in_update WHERE incident = ?', $id);
  }

  # Add new channels
  my $old_channels
    = $db->query('SELECT name FROM channels c JOIN incident_channels ic ON ic.channel = c.id WHERE ic.incident = ?',
    $id)->arrays->map(sub { $_->[0] })->to_array;
  for my $channel (@{$incident->{channels}}) {
    $db->query(
      'INSERT INTO channels (name) SELECT ? WHERE NOT EXISTS (SELECT 1 FROM channels WHERE name = ?)
       ON CONFLICT DO NOTHING', $channel, $channel
    );
    my $cid = $db->query('SELECT id FROM channels WHERE name = ? LIMIT 1', $channel)->hash->{id};
    $db->query(
      'INSERT INTO incident_channels (incident, channel)
       SELECT ?, ? WHERE NOT EXISTS (SELECT 1 FROM incident_channels WHERE incident = ? AND channel = ?)
       ON CONFLICT DO NOTHING', $id, $cid, $id, $cid
    );

    @$old_channels = grep { $_ ne $channel } @$old_channels;
  }

  # Remove old channels that are no longer relevant
  for my $channel (@$old_channels) {
    my $cid = $db->query('SELECT id FROM channels WHERE name = ? LIMIT 1', $channel)->hash->{id};
    $db->query('DELETE FROM incident_channels WHERE incident = ? AND channel = ?', $id, $cid);
  }
}

sub _map ($self, $incident) {
  return undef unless $incident;
  @{$incident}{qw(isActive inReview inReviewQAM)}
    = (delete $incident->{active}, delete $incident->{review}, delete $incident->{review_qam});
  return $incident;
}

sub _log ($self, $level, $data) {
  $self->log->$level(Mojo::JSON::encode_json($data));
}

1;
