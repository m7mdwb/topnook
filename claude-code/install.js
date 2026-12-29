// Lets Topnook show what Claude Code is doing. Adds a small hook to your Claude Code settings.
//   node claude-code/install.js            switch on
//   node claude-code/install.js --remove   switch off
// Your settings file is copied first, and hooks that aren't Topnook's are left alone.
const fs = require('fs'), os = require('os'), path = require('path');

const claude = process.env.CLAUDE_CONFIG_DIR || path.join(os.homedir(), '.claude');
const settingsLink = path.join(claude, 'settings.json');
// Some people keep this file elsewhere and link to it. The link stays.
const settingsFile = fs.existsSync(settingsLink) ? fs.realpathSync(settingsLink) : settingsLink;
const hookFile = path.join(claude, 'hooks', 'topnook-status.js');
const events = {
  UserPromptSubmit: null, PreToolUse: 'AskUserQuestion|ExitPlanMode', Notification: null,
  PostToolUse: null, Stop: null, SessionEnd: null,
};

let settings = {};
if (fs.existsSync(settingsFile)) {
  const text = fs.readFileSync(settingsFile, 'utf8');
  try { settings = JSON.parse(text); } catch (e) {
    console.error(`${settingsFile} isn't valid JSON, so nothing was changed: ${e.message}`);
    process.exit(1);
  }
  // Only the first time, so the copy stays the one from before Topnook.
  const copy = `${settingsLink}.before-topnook`;
  if (!fs.existsSync(copy)) fs.writeFileSync(copy, text, { encoding: 'utf8', mode: 0o600 });
}

const hooks = settings.hooks || {};
const isOurs = (hook) => JSON.stringify(hook).includes('topnook-status.js');
for (const event of Object.keys(hooks)) {
  if (!Array.isArray(hooks[event])) continue;
  hooks[event] = hooks[event]
    .map((group) => Array.isArray(group.hooks) ? { ...group, hooks: group.hooks.filter((h) => !isOurs(h)) } : group)
    .filter((group) => !Array.isArray(group.hooks) || group.hooks.length > 0);
  if (hooks[event].length === 0) delete hooks[event];
}

const remove = process.argv.includes('--remove');
if (remove) {
  fs.rmSync(hookFile, { force: true });
} else {
  fs.mkdirSync(path.dirname(hookFile), { recursive: true });
  fs.copyFileSync(path.join(__dirname, 'topnook-status.js'), hookFile);
  // Node moves when it's updated, so it's looked up each time. Without Node this does nothing.
  const command = `for n in "$(command -v node)" /opt/homebrew/bin/node /usr/local/bin/node "${process.execPath}"; do [ -x "$n" ] && exec "$n" "${hookFile}"; done; exit 0`;
  for (const [event, matcher] of Object.entries(events)) {
    const hook = { type: 'command', command, timeout: 5 };
    (hooks[event] = hooks[event] || []).push(matcher ? { matcher, hooks: [hook] } : { hooks: [hook] });
  }
}
if (Object.keys(hooks).length) settings.hooks = hooks; else delete settings.hooks;
fs.mkdirSync(claude, { recursive: true });
const temp = `${settingsFile}.${process.pid}.tmp`;
fs.writeFileSync(temp, JSON.stringify(settings, null, 2) + '\n', { encoding: 'utf8', mode: 0o600 });
fs.renameSync(temp, settingsFile);
console.log(remove ? 'Topnook\'s Claude Code hook is off.' : 'Topnook will show what Claude Code is doing, from your next Claude Code session.');
