<script setup>
import {computed} from 'vue';
import {useRoute} from 'vue-router';
import {useConfigStore} from '@/stores/config';
import {useSubmissionDetailStore} from '@/stores/submission_detail';
import {usePolling} from '../composables/polling';
import SubmissionBuildSummary from './SubmissionBuildSummary.vue';
import StatusBadge from './StatusBadge.vue';
import RequestLink from './RequestLink.vue';
import SmeltLink from './SmeltLink.vue';
import SubmissionDetailsIcons from './SubmissionDetailsIcons.vue';
import {getGitSmeltUrl} from '../utils/smelt';

const route = useRoute();
const submissionDetailStore = useSubmissionDetailStore();
const configStore = useConfigStore();

usePolling(() => submissionDetailStore.fetchSubmission(route.params.id, route.query));

const hasSmeltLink = computed(() => {
  const sub = submissionDetailStore.submission;
  return Boolean(sub && (['ibs', 'smelt'].includes(sub.type || 'ibs') || getGitSmeltUrl(sub, configStore.smeltUrl)));
});

const results = computed(() => {
  if (!submissionDetailStore.summary) return [];
  const parts = Object.entries(submissionDetailStore.summary).map(([status, count]) => ({
    count,
    status
  }));
  // Ensure 'passed' stays first if it exists, matching the old behavior
  return parts.sort((a, b) => (a.status === 'passed' ? -1 : b.status === 'passed' ? 1 : 0));
});

const baseParams = computed(() => {
  const buildInfo = submissionDetailStore.submission?.buildInfo;
  if (!buildInfo) return {};
  const params = {build: buildInfo.builds};
  if (buildInfo.distri && buildInfo.distri !== 'sle') params.distri = buildInfo.distri;
  params.not_group_glob = configStore.openqaNotGroupGlob;
  return params;
});

const sortedBuilds = computed(() => {
  return Object.keys(submissionDetailStore.jobs).sort().reverse();
});
</script>

<template>
  <div v-if="submissionDetailStore.exists === false"><p>Submission does not exist.</p></div>
  <div v-else-if="submissionDetailStore.exists === true">
    <div class="d-flex align-items-center justify-content-between mb-3" v-if="submissionDetailStore.submission">
      <SubmissionDetailsIcons :incident="submissionDetailStore.submission" class="fs-4" />
    </div>

    <div
      class="alert alert-danger"
      v-if="submissionDetailStore.submission?.rejection_reason && !submissionDetailStore.submission?.approved"
      role="alert"
    >
      <strong>Approval Rejected:</strong> {{ submissionDetailStore.submission.rejection_reason }}
    </div>

    <div class="external-links" v-if="submissionDetailStore.submission">
      <div class="packages">
        <h2>Packages</h2>
        <ul>
          <li v-for="pkg in submissionDetailStore.submission.packages" :key="pkg">
            {{ pkg }}
          </li>
        </ul>
      </div>
      <div class="smelt-link" v-if="hasSmeltLink">
        <h2>Link to Smelt</h2>
        <p>
          <SmeltLink :incident="submissionDetailStore.submission" />
        </p>
      </div>
      <div class="request-link">
        <h2>Source Link</h2>
        <p>
          <RequestLink :incident="submissionDetailStore.submission" />
        </p>
      </div>
    </div>

    <div class="submission-results" v-if="submissionDetailStore.submission">
      <h2>Per Submission Results</h2>
      <p v-if="!submissionDetailStore.submission.buildInfo">No submission build found</p>
      <p v-else>
        <StatusBadge
          v-for="part in results"
          :key="part.status"
          :status="part.status"
          :count="part.count"
          :base-params="baseParams"
        />
      </p>
    </div>

    <div class="submission-aggregates" v-if="!!sortedBuilds.length">
      <h2>Aggregate Runs Including This Submission</h2>
      <SubmissionBuildSummary
        v-for="build in sortedBuilds"
        :key="build"
        :build="build"
        :jobs="submissionDetailStore.jobs[build]"
      />
    </div>

    <div class="details" v-if="submissionDetailStore.submission?.scminfo">
      <h2>Further details</h2>
      <table class="table table-sm">
        <tr>
          <th>SCM Info</th>
          <td>{{ submissionDetailStore.submission.scminfo }}</td>
        </tr>
      </table>
    </div>
  </div>
  <div v-else><i class="fas fa-sync fa-spin"></i> Loading submission...</div>
</template>
