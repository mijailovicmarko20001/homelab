# 0006: Laptops run lid-closed with battery capped at 80%

- **Status:** accepted
- **Date:** 2026-12-08

## Context

Laptops as servers are plugged in 24/7. Lithium batteries kept at 100% wear out fast and can swell. Closing the lid normally suspends the machine.

## Decision

- `systemd-logind` ignores lid switch events (`bootstrap/host/logind-lid.conf`).
- TLP caps charging at 75-80% (`bootstrap/host/tlp-battery.conf`).
- BIOS "Power On with AC Attach" is enabled so nodes boot themselves after a power cut.
- The battery stays in as a built-in UPS for short outages.

## Consequences

- Check battery health every few months with `sudo tlp-stat -b`. Retire a battery that swells.
- Keep laptops somewhere ventilated; lid-closed raises temperatures. Watch `sensors`.
