#!/usr/bin/env node
'use strict';

const childProcess = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const configHome = process.env.XDG_CONFIG_HOME || path.join(os.homedir(), '.config');
const stateDir = process.env.AGENT_STATE_DIR || path.join(configHome, 'agents', 'state');
const stylesDir = path.join(configHome, 'agents', 'styles');

function exists(file) {
  try {
    fs.accessSync(file);
    return true;
  } catch (error) {
    if (error.code === 'ENOENT') return false;
    throw error;
  }
}

function sessionCapabilities() {
  const script = path.join(configHome, 'agents', 'hooks', 'session-capabilities.sh');
  try {
    return childProcess.execFileSync('bash', [script], { encoding: 'utf8', timeout: 3000 }).trim();
  } catch {
    return 'AGENT_UNFENCE: unknown (session-capabilities.sh failed) -- run printenv AGENT_UNFENCE before saying what this session can or can\'t do.';
  }
}

function sessionStart() {
  const contexts = [];
  const lofiOff = path.join(stateDir, 'lofi-off');
  if (!exists(lofiOff)) {
    contexts.push(fs.readFileSync(path.join(stylesDir, 'lofi.md'), 'utf8'));
  }

  contexts.push(sessionCapabilities());

  process.stdout.write(JSON.stringify({
    additionalContext: contexts.join('\n\n---\n\n'),
  }));
}

function main() {
  switch (process.argv[2]) {
    case 'session-start':
      sessionStart();
      break;
    default:
      throw new Error(`unknown context adapter command: ${process.argv[2] || '<missing>'}`);
  }
}

try {
  main();
} catch (error) {
  const message = error instanceof Error ? error.message : String(error);
  process.stderr.write(`Copilot context adapter failed: ${message}\n`);
  process.exit(1);
}
