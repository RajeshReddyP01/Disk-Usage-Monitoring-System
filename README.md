\# Disk Usage Monitoring System



\## Overview

This project monitors Linux server disk usage and generates alerts if usage exceeds a threshold.



\## Technologies Used

\- Shell Scripting

\- Linux

\- Cron

\- Slack Alerts

\- Email Alerts



\## Features



\- Disk monitoring

\- Threshold alerts

\- Logging

\- Email notifications

\- Slack notifications

\- Error handling



\## Project Architecture



Scheduler(Cron)

&#x20;     ↓

check\_disk.sh

&#x20;     ↓

Disk Usage Check

&#x20;     ↓

Compare Threshold

&#x20;     ↓

Generate Alert

&#x20;     ↓

Log / Email / Slack



\## Usage



Make executable:



```bash

chmod +x check\_disk.sh

```



Run:



```bash

./check\_disk.sh

```



Custom threshold:



```bash

./check\_disk.sh -t 90

```



Quiet mode:



```bash

./check\_disk.sh -q

```

