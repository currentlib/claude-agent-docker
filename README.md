# Claude Agent Box

Run Claude Code agents in Docker, one per folder, and drive them from
[claude.ai/code](https://claude.ai/code) or the Claude app via Remote Control.
Each agent appears under its own name in the Remote Control list and starts in
its folder. Agents can't reach your host or the open internet, only what the
squid proxy allows.

```
./box ~/code/api            # agent "api" appears in Remote Control
./box rm api                # gone
```

## Requirements

- Linux host with Docker Engine and the Compose plugin (v2.24+)
- A claude.ai account. Log in with OAuth; an `ANTHROPIC_API_KEY` stops Remote Control from starting.

## First run

```bash
git clone <this repo> claude-agent-box && cd claude-agent-box
./box ~/code/myproject      # builds the image, starts the stack, adds agent "myproject"
./box shell myproject
claude                      # log in once: open the URL in your browser, paste the code back
```

Then `/exit`. Wait a few seconds, then open claude.ai/code or the Claude app
and pick `myproject`. The login is on the `claude-home` volume, shared by all
agents, so you only do this once. Every new agent starts logged in, with its
folder already trusted and permission prompts off.

## Commands

```
./box                      start everything and list agents
./box <folder> [name]      add an agent for <folder> and start it; it appears
                           as <name> (default: folder name) in Remote Control
./box rm <name>            remove an agent (the folder itself is untouched)
./box shell <name>         bash inside an agent, in its folder
./box logs [name]          follow output of one agent (or everything)
./box proxy [open|strict]  show or switch squid: strict = allowlist,
                           open = any website except your LAN
./box update               rebuild the image (newer Claude Code), recreate agents
./box down                 stop everything; ./box brings it all back
./box <anything else>      passed to docker compose, e.g. ./box ps
```

Every service has `restart: unless-stopped`. With Docker enabled at boot
(`sudo systemctl enable docker`), agents come back after a reboot.

## How it works

```
 claude.ai / app ──► squid (proxy) ──► internet (allowlist)
                        ▲
   agent-api ───────────┤   isolated network (no other route out)
   agent-web ───────────┘
        │ DOCKER_HOST
        ▼
      dind ──► preview (Caddy) ──► host ports 3000 / 5173 / 9900
```

- `./box <folder>` writes `agents/<name>.yml` (extends `agent.base.yml`) and adds
  it to `COMPOSE_FILE` in `.env`. Agents are ordinary services of this compose
  project, so `docker compose ps`, Docker Desktop and Portainer group them.
- Each agent sees only its folder, mounted at the **same path as on the host**. This keeps two things working:
  - Docker: the shared `dind` resolves bind mounts in its own filesystem, where
    every agent folder is mounted at the same path (`agents/.dind.yml`, written by `./box`).
  - Memory: Claude keys memory and history by folder path, so agents don't mix them.
- Sessions run with `--permission-mode bypassPermissions`, and on start the
  entrypoint marks the agent's folder as trusted, so nothing asks for approval.
  Containment comes from the container and the proxy. Edit the `command` in
  `box` if you want prompts.
- Template changes (limits, env) go in `agent.base.yml` and apply on the next `./box`.
  Per-agent limits: `AGENT_CPUS` / `AGENT_MEMORY` in `.env` (default 2 / 4g).

## Proxy

`squid.conf` holds the fixed rules; the site rules come from `squid.d/`:

- `strict.conf` (default): Claude, GitHub, npm, PyPI, Docker Hub / GHCR / Quay,
  Debian / Ubuntu / Alpine packages. More ecosystems are listed there commented out.
- `open.conf`: any site on ports 80/443, except LAN, host and link-local addresses.

`./box proxy open|strict` switches (`SQUID_MODE` in `.env`) and restarts only
squid; running sessions keep going. Non-HTTP traffic (ssh, raw TCP) is blocked
in both modes, so clone over HTTPS.

Add a domain in strict mode:

```bash
docker compose logs proxy | grep TCP_DENIED     # find the exact host
# add a dstdomain line to squid.d/strict.conf, then:
./box restart proxy
```

## Preview a running app

`preview` reverse-proxies ports 3000, 5173 and 8000 from `dind` to the host
(`localhost:3000`, `:5173`, `:9900`), so you can open an app an agent started
in Docker without giving the agent a route out. Edit `Caddyfile` and `ports:`
for other ports.

## Samba (optional)

One SMB share, `agents`, with every agent's folder as a subfolder, wherever it
lives on the host. `./box <folder>` / `./box rm` keep it up to date (samba
restarts for a second). Enable it in `.env`:

```bash
COMPOSE_PROFILES=samba
SAMBA_PASSWORD=<something strong>
```

Then `./box`. Open `\\<host-ip>\agents` (Windows) or `smb://<host-ip>/agents`,
user `claude`. Files created over SMB are owned by your host user (`BOX_UID` /
`BOX_GID`, filled by `./box`), so agents can edit them. The share is visible to
your whole LAN.

## What's contained, what isn't

- Agents: no capabilities (`cap_drop: [ALL]`), no privilege escalation,
  memory/CPU/pids capped, no network route except through squid.
- `dind`: by default `privileged: true` (standard for Docker-in-Docker). An agent can
  start a privileged container inside it, which is a plausible path to host-kernel
  access. Fix: install [Sysbox](https://github.com/nestybox/sysbox) on the host and set
  `DIND_RUNTIME=sysbox-runc` in `.env`; dind then runs unprivileged in a user
  namespace. If dind fails to start after switching, remove its old storage:
  `./box down && docker volume rm claude-agent-box_dind-storage` (images are re-pulled).
  Either way dind only sees the agent folders, not the rest of the host, but any
  agent can reach every agent folder via `docker run -v`, so folders are context
  separation, not a security boundary.
- Agent folders are mounted read-write by design.
