#!/usr/bin/env bash
set -euo pipefail

# No credential copying: ~/.claude lives on the shared `claude-home` volume and
# you log in once with `./box shell <agent>` -> `claude`.

# ~/.bashrc is on that volume too, so ensure the alias on every start.
grep -q "^alias claude=" /home/node/.bashrc 2>/dev/null || \
  echo "alias claude='claude --dangerously-skip-permissions'" >> /home/node/.bashrc

# Pre-accept the folder-trust prompt for this agent's folder and the one-time
# bypass-permissions warning, so a new agent works without any prompt.
node - "$PWD" <<'JS' || echo "entrypoint: could not pre-trust $PWD" >&2
const fs = require("fs"), path = require("path");
const home = process.env.HOME, dir = process.argv[2];
function edit(file, change) {          // atomic; never overwrites a file it can't parse
  let j = {};
  try { j = JSON.parse(fs.readFileSync(file, "utf8")); } catch (e) { if (e.code !== "ENOENT") throw e; }
  if (!change(j)) return;
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file + ".box-tmp", JSON.stringify(j, null, 2));
  fs.renameSync(file + ".box-tmp", file);
}
if (dir !== "/" && dir !== home) edit(path.join(home, ".claude.json"), j => {
  const p = ((j.projects ??= {})[dir] ??= {});
  return p.hasTrustDialogAccepted ? false : (p.hasTrustDialogAccepted = true);
});
edit(path.join(home, ".claude", "settings.json"), j =>
  j.skipDangerousModePermissionPrompt ? false : (j.skipDangerousModePermissionPrompt = true));
JS

if [ -n "${ANTHROPIC_API_KEY:-}" ]; then
  echo "entrypoint: WARNING - ANTHROPIC_API_KEY is set; Remote Control will refuse to start." >&2
fi

exec "$@"
