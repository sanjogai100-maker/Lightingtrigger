# Lightingtrigger

Keeps the Lightning AI Studio **`ai`** running continuously without crossing the Free plan's 4-hour paid-session limit.

## How the loop works

1. After every Studio boot, `~/.lightning_studio/on_start.sh` starts `~/vps/trigger-after-boot.sh` in the background.
2. The trigger waits until **3.5 hours after boot**, then sends a GitHub `repository_dispatch` event (`restart-studio`) to this repository.
3. `.github/workflows/keepalive.yml` runs on a GitHub-hosted runner: it stops Studio `ai`, starts it again, waits until its status is `running`, and exits.
4. The restart resets the 4-hour free window and starts the 3.5-hour timer again for the next cycle.

No credentials are stored in this public repository.

## One-time setup

### 1. Add Lightning credentials as GitHub Actions secrets

Repository **Settings -> Secrets and variables -> Actions -> New repository secret**. Use one of:

- `LIGHTNING_API_KEY` — preferred, long-lived Lightning API key.
- `LIGHTNING_LOGIN_JSON` — the raw JSON contents of `~/.lightning/login.json` from the sandbox. The current login expires **2027-01-06 17:33 UTC**, so it must be replaced before then if used.

The workflow exports `LIGHTNING_API_KEY`, or writes `LIGHTNING_LOGIN_JSON` to `~/.lightning/login.json` (mode 600) on the runner.

### 2. Create the trigger token for the Studio

Create a **fine-grained GitHub PAT**:

- Repository access: only `sanjogai100-maker/Lightingtrigger`
- Permission: **Contents: Read and write** (required for `repository_dispatch`)
- Short expiration date

### 3. Install the boot timer inside the Studio

From the old sandbox, fetch the repo onto the Studio and run the installer with a TTY so the token prompt works:

```bash
ssh -t ai 'git clone https://github.com/sanjogai100-maker/Lightingtrigger ~/Lightingtrigger 2>/dev/null || git -C ~/Lightingtrigger pull --ff-only'
ssh -t ai 'bash ~/Lightingtrigger/vps/install-trigger.sh'
```

Or run the same two commands inside the Studio terminal itself (without the `ssh -t ai ...` wrapper).

The installer:

- installs `~/vps/trigger-after-boot.sh`
- stores the token in `~/vps/github_trigger.token` (mode 600); it prompts for it hidden
- adds a `# >>> lightning-trigger >>>` block at the top of `~/.lightning_studio/on_start.sh` (existing content is kept)
- starts the timer immediately

Re-running the installer updates the trigger script without duplicating the boot hook.

### 4. Disable the old external restart automation

Pause or delete the old OpenCode automation `restart-lightning-vps` (id `aut_2c81c4daa001JFHrjeuTQs72jv`). It restarts the Studio every 3 hours, so the 3.5-hour trigger would never fire while it is active.

### 5. Test one restart

GitHub -> **Actions -> Lightning Studio Keepalive -> Run workflow**. A restart takes roughly 2.5-4 minutes. The run should finish green with the Studio status `running`.

This manual restart resets the 3.5-hour timer in the Studio.

## Checking status

- On the Studio: `tail -20 ~/vps/trigger.log`
- In GitHub: **Actions** tab of this repository
- `ssh ai 'pgrep -af trigger-after-boot'` should show one running trigger process while the Studio is up.

## Notes and limits

- The trigger delay is `TRIGGER_DELAY_SECONDS` (default `12600` = 3.5 hours). `RESTART_GRACE_SECONDS` (default 1200) re-dispatches if the Studio is still running 20 minutes after a successful dispatch.
- If a dispatch fails (bad token/network), it retries every 5 minutes.
- On the Free plan the Studio auto-sleeps after 10 idle minutes. The in-Studio timer can only fire if the Studio stays awake until the 3.5-hour mark; if it sleeps earlier, no trigger is sent. Keep the Studio active (for example via the existing service) or use an external scheduler as a fallback.
- The 3.5-hour restart keeps the session under the 4-hour Free window; the Studio remains billed normally if it runs past 4 hours without a restart.
- If the workflow reports missing credentials, fix the repository secrets. If the trigger log shows HTTP 401/403/404, recreate the fine-grained PAT with **Contents: Read and write** on this repository.
