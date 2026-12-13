#!/usr/bin/env node
// Copyright SUSE LLC
// SPDX-License-Identifier: GPL-2.0-or-later
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {UserAgent} from '@mojojs/core';
import ServerStarter from '@mojolicious/server-starter';
import {chromium} from 'playwright';
import AxeBuilder from '@axe-core/playwright';

const env = process.env;
const skip = env.TEST_ONLINE === undefined ? 'set TEST_ONLINE to enable this test' : false;

test('Accessibility audits', {skip, timeout: 60000}, async t => {
  const server = await ServerStarter.newServer();
  await server.launch('perl', ['t/wrappers/ui.pl'], {env: {...process.env, UI_TEST_SCHEMA: 'js_ui_test_a11y'}});
  const browser = await chromium.launch(env.TEST_HEADLESS === '0' ? {headless: false} : {});
  const context = await browser.newContext();
  const page = await context.newPage();
  const url = server.url();

  const errorLogs = [];
  page.on('console', message => {
    if (message.type() === 'error') {
      errorLogs.push(message.text());
    }
  });

  // Wait for the server to be ready
  const ua = new UserAgent();
  await ua.get(url, {timeout: 10000}).catch(error => console.warn(error));

  const checkAccessibility = async name => {
    await t.test(`Audit ${name}`, async () => {
      const results = await new AxeBuilder({page})
        .analyze()
        .catch(error => assert.fail(`Failed to analyze ${name}: ${error.message}`));
      if (results.violations.length > 0) {
        console.log(`Violations on ${name}:`, JSON.stringify(results.violations, null, 2));
      }
      assert.equal(results.violations.length, 0, `Should have no accessibility violations on ${name}`);
    });
  };

  try {
    await page.goto(url, {waitUntil: 'networkidle'});
    await page.waitForSelector('.navbar', {timeout: 5000});
    await checkAccessibility('Active Incidents (Home)');

    await page.click('text=Blocked');
    await page.locator('h1', {hasText: 'Blocked by Tests'}).waitFor();
    await page.getByPlaceholder('Search for submission/package').waitFor();
    await checkAccessibility('Blocked by Tests');

    await page.click('text=Repos');
    await page.locator('h1', {hasText: 'Test Repos'}).waitFor();
    await page.locator('tr:has-text("Submissions")').first().waitFor();
    await checkAccessibility('Test Repos');

    await page.goto(`${url}/submission/16860?project=SUSE:Maintenance:16860&type=smelt`, {waitUntil: 'networkidle'});
    await page.waitForSelector('.packages ul', {timeout: 5000});
    await checkAccessibility('Incident Details');
  } catch (error) {
    assert.fail(`Navigation or selection failed: ${error.stack ?? error.message}`);
  } finally {
    await context.close();
    await browser.close();
    await server.close();
  }

  if (errorLogs.length > 0) {
    assert.fail(`Unexpected console errors found:\n${errorLogs.join('\n')}`);
  }
});
