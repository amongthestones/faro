# Security

Faro runs entirely locally. It does not send telemetry or talk to a network. It reads this Mac's own Tailscale address from the local Tailscale app, if installed. Stop and Restart signal processes on this Mac using hardcoded `/bin/kill` after checking the PID still matches the expected command.

Report vulnerabilities privately via [GitHub Security Advisories](https://github.com/amongthestones/faro/security/advisories/new). Please do not open a public issue for a report that could be used to stop or relaunch the wrong process.
