# Daily gift reminders

The local Windows task `PHI+ CRM - Daily Gift Reminders` runs the repository
wrapper at 11:00 AM local machine time. This computer uses Arabian Standard
Time (UTC+04:00), so 11:00 local equals 10:00 Asia/Damascus (UTC+03:00).

The task runs only while the current Windows user is logged in, and the
computer must be on at 11:00 AM. The wrapper also checks the current Damascus
hour and safely skips normal execution unless it is 10:00 there. The
`-Force` switch is reserved for an authorised manual validation run.

The wrapper clears HTTP proxy variables only in its own PowerShell process and
its child Python process. It does not change Windows or user-wide proxy
settings.

Wrapper: `ops/run_daily_gift_reminders.ps1`

Log: `%TEMP%\PHIPlusCRM\logs\daily-gift-reminders.log`

Inspect the task:

```powershell
schtasks /query /tn "PHI+ CRM - Daily Gift Reminders" /fo LIST /v
```

Disable or re-enable it:

```powershell
Disable-ScheduledTask -TaskName "PHI+ CRM - Daily Gift Reminders"
Enable-ScheduledTask -TaskName "PHI+ CRM - Daily Gift Reminders"
```
