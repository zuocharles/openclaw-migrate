# VPS → Windows Migration Guide

Charles's specific path: AWS EC2 (Ubuntu) → Dell XPS 13 (Windows)

---

## Prerequisites

On the Windows machine, before starting:

1. **Install OpenClaw:**
   ```powershell
   # PowerShell as Administrator
   iwr -useb https://openclaw.ai/install.ps1 | iex
   ```

2. **Install Tailscale** (so your Mac can SSH to it):
   - Download from tailscale.com/download/windows
   - Sign in with your Tailscale account
   - Note the 100.x.x.x IP shown in Tailscale tray icon

3. **Enable OpenSSH** (so SCP can transfer files):
   ```powershell
   # PowerShell as Administrator
   Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0
   Start-Service sshd
   Set-Service -Name sshd -StartupType Automatic
   ```

4. **Enable "Keep running with lid closed":**
   - Control Panel → Power Options → "Choose what closing the lid does"
   - Set to "Do nothing" (plugged in)

---

## Step 1: Run Preflight on VPS (from your Mac)

```bash
cd ~/Desktop/Product/openclaw-migrate

# Copy preflight.sh to VPS and run it
ssh -i "/Users/charleszuo/Desktop/OpenClaw Key.pem" ubuntu@100.79.139.114 "bash -s" < preflight.sh
```

Review the output. Fix any FAIL items before continuing.

---

## Step 2: Run Migration (from your Mac)

```bash
bash migrate.sh \
  --source ubuntu@100.79.139.114 \
  --key "/Users/charleszuo/Desktop/OpenClaw Key.pem" \
  --target windows \
  --win-user YOUR_WINDOWS_USERNAME \
  --win-ip YOUR_WINDOWS_TAILSCALE_IP
```

Replace:
- `YOUR_WINDOWS_USERNAME` → the username on your Dell XPS 13 (check with `whoami` in PowerShell)
- `YOUR_WINDOWS_TAILSCALE_IP` → the 100.x.x.x IP from Tailscale on the Windows machine

This will:
- Run preflight on VPS
- Create a backup tarball
- Transfer it to Windows via SCP
- Extract to `C:\Users\YOUR_USERNAME\.openclaw\`
- Fix Linux paths → Windows paths

---

## Step 3: Run Healthcheck on Windows

On the Dell XPS 13, open PowerShell:

```powershell
# Copy healthcheck.ps1 to the machine first (or clone the repo)
.\healthcheck.ps1
```

Review the output. Fix any FAIL items.

---

## Step 4: Start Gateway on Windows

```powershell
openclaw gateway start
```

Or to run as a background service (auto-start on boot):
```powershell
# Register as Windows Service
openclaw gateway install-service
```

---

## Step 5: Verify

1. Open browser → `http://127.0.0.1:18789/` → dashboard loads
2. Send Discord message to Locke → she responds
3. Ask Locke to `web_search` something → results return
4. Wait for cron overnight → agents run automatically

---

## Step 6: Decommission VPS

Only after Step 5 is fully confirmed:

1. AWS Console → EC2 → Instances → Terminate
2. EC2 → Elastic IPs → Release any unassociated IPs
3. Remove old VPS from Tailscale admin panel

---

## Common Issues on Windows

| Problem | Fix |
|---------|-----|
| `openclaw` not found after install | Restart PowerShell, or add to PATH manually |
| SCP fails | Make sure OpenSSH Server is running: `Start-Service sshd` |
| Paths still show `/home/ubuntu` | Run `Get-Content ~/.openclaw/openclaw.json` and manually replace |
| Gateway won't start | Check Windows Firewall isn't blocking port 18789 |
| Discord bots offline | Restart gateway — they reconnect automatically within 3 min |
| Brave API key missing error | Open `~/.openclaw/openclaw.json`, verify `tools.web.search.apiKey` has your key |
