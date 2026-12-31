# Lightingtrigger

Keeps the Lightning AI Studio **`ai`** running continuously without crossing the Free plan's 4-hour paid-session limit.

## How the loop works

1. After every Studio boot, `~/.lightning_studio/on_start.sh` starts `~/vps/trigger-after-boot.sh` in the background.
2. The trigger waits until **3 hours 50 minutes after boot**, runs a bounded pre-restart quick backup, then sends a GitHub `repository_dispatch` event (`restart-studio`) to this repository.
3. `.github/workflows/keepalive.yml` runs on a GitHub-hosted runner: it stops Studio `ai`, starts it again, waits until its status is `running`, and exits.
4. The restart resets the 4-hour free window and starts the 3h50m timer again for the next cycle.

There is **no scheduled GitHub cron**. Restarts happen only when the Studio timer sends `restart-studio` (or when you manually run the workflow with `workflow_dispatch`).

No credentials are stored in this public repository.

## One-time setup

### 1. Add Lightning credentials as GitHub Actions secrets

Repository **Settings -> Secrets and variables -> Actions -> New repository secret**. Use one of:

- `LIGHTNING_API_KEY` — preferred, long-lived service-account key. No rotation workaround is needed.
- `LIGHTNING_LOGIN_JSON` — the raw JSON contents of `~/.lightning/login.json` from a `lightning login --no-browser --no-keychain` session. The CLI refreshes this login when needed, and Lightning rotates the refresh token on every refresh. To persist the rotated token for the next run, this repo also needs `GH_SECRETS_TOKEN` (next bullet).

If you use `LIGHTNING_LOGIN_JSON`, also create `GH_SECRETS_TOKEN`:

- A **fine-grained GitHub PAT** limited to `sanjogai100-maker/Lightingtrigger` with **Secrets: Read and write** (Repository permissions -> Secrets).
- The workflow uses it only in the final "Persist refreshed Lightning login" step to write the updated login JSON back to `LIGHTNING_LOGIN_JSON`.
- If you switch to `LIGHTNING_API_KEY` later, you can remove `LIGHTNING_LOGIN_JSON` and `GH_SECRETS_TOKEN`.

Do not keep the same login JSON in two places: the refresh token is single-use, and reusing an old one revokes the login.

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

Pause or delete the old OpenCode automation `restart-lightning-vps` (id `aut_2c81c4daa001JFHrjeuTQs72jv`). It restarts the Studio every 3 hours, so the 3h50m trigger would never fire while it is active.

### 5. Test one restart

GitHub -> **Actions -> Lightning Studio Keepalive -> Run workflow**. A restart takes roughly 2.5-4 minutes. The run should finish green with the Studio status `running`.

This manual restart resets the 3h50m timer in the Studio.

## Checking status

- On the Studio: `tail -20 ~/vps/trigger.log`
- In GitHub: **Actions** tab of this repository
- `ssh ai 'pgrep -af trigger-after-boot'` should show one running trigger process while the Studio is up.

## Notes and limits

- The trigger delay is `TRIGGER_DELAY_SECONDS` (default `13800` = 3 hours 50 minutes). `RESTART_GRACE_SECONDS` (default 1200) re-dispatches if the Studio is still running 20 minutes after a successful dispatch.
- If a dispatch fails (bad token/network), it retries every 5 minutes.
- On the Free plan the Studio auto-sleeps after 10 idle minutes. The in-Studio timer can only fire if the Studio stays awake until the 3h50m mark; if it sleeps earlier, no trigger is sent. Keep the Studio active (for example via the existing service) or use an external scheduler as a fallback.
- The 3h50m restart keeps the session under the 4-hour Free window; the Studio remains billed normally if it runs past 4 hours without a restart.
- If the workflow reports missing credentials, fix the repository secrets. If the trigger log shows HTTP 401/403/404, recreate the fine-grained PAT with **Contents: Read and write** on this repository.

## Rotating the Studio trigger token

1. Create a new fine-grained GitHub PAT for this repository with **Contents: Read and write**.
2. Replace the token file and keep the existing timer running:
   ```bash
   ssh -t ai 'rm -f ~/vps/github_trigger.token && bash ~/Lightingtrigger/vps/install-trigger.sh'
   ```
   Paste the new token when prompted. The installer stores it at `~/vps/github_trigger.token` with mode 600.
3. Revoke the old token.

## Rotating the GitHub secret token

If `GH_SECRETS_TOKEN` is a classic PAT or is about to expire, replace it with a fine-grained PAT that has only **Secrets: Read and write** on this repository. Update the repository secret `GH_SECRETS_TOKEN` before revoking the old one.
