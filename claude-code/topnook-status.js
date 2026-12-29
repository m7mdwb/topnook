// Tells Topnook what Claude Code is doing: working, waiting or done.
// Writes one small file per session to ~/Library/Caches/Topnook/claude.
// Holds only the state, the project folder's name and times. No prompts, no output.
// It must never get in Claude's way: every problem ends in a silent exit 0.
const fs = require('fs'), os = require('os'), path = require('path');

try {
  // Background "claude -p" runs aren't anyone waiting on anything.
  if ((process.env.CLAUDE_CODE_ENTRYPOINT || '').startsWith('sdk')) process.exit(0);

  const input = JSON.parse(fs.readFileSync(0, 'utf8'));
  const id = String(input.session_id || '').replace(/[^\w-]/g, '');
  if (!id) process.exit(0);

  const dir = process.env.TOPNOOK_STATUS_DIR || path.join(os.homedir(), 'Library/Caches/Topnook/claude');
  const file = path.join(dir, id + '.json');
  const event = input.hook_event_name;

  if (event === 'SessionEnd' || event === 'Interrupt') {
    fs.rmSync(file, { force: true });
    process.exit(0);
  }

  let old = null;
  try { old = JSON.parse(fs.readFileSync(file, 'utf8')); } catch {}

  let state = null;
  if (event === 'UserPromptSubmit') state = 'working';
  else if (event === 'PreToolUse' || event === 'PermissionRequest') state = 'waiting';
  else if (event === 'Stop' || event === 'StopFailure') state = 'done';
  else if (event === 'Notification') {
    if (input.notification_type === 'permission_prompt') state = 'waiting';
    else if (input.notification_type === 'idle_prompt' && old && old.state === 'working') state = 'done';
  } else if (event === 'PostToolUse' && old && old.state !== 'done') state = 'working';
  if (!state) process.exit(0);

  const now = Date.now();
  const cwd = input.cwd || process.cwd();
  const next = {
    session: id,
    state,
    project: old ? old.project : (cwd === os.homedir() ? '' : path.basename(cwd)),
    app: process.env.__CFBundleIdentifier || (old && old.app) || '',
    since: old && old.state === state && event !== 'UserPromptSubmit' ? old.since : now,
    updated: now,
  };
  fs.mkdirSync(dir, { recursive: true });
  const temp = file + '.' + process.pid + '.tmp';
  fs.writeFileSync(temp, JSON.stringify(next), 'utf8');
  fs.renameSync(temp, file);
} catch {}
process.exit(0);
