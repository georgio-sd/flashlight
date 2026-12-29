<!-- Copyright 2020-2026 Samson (https://github.com/georgio-sd). SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE) -->
# Data migrations

`upgrade-<from>-<to>.sh` brings the data on EFS from release `<from>` to the next release `<to>`. A release ships
one only if its data need a one-off change. The first is `upgrade-1.1-1.2.sh`: Roundcube's own user.

Each migration is named in `migrations` in `system/upgrade-data` (the step `<from>-<to>`; a step that isn't listed
runs no script) and also goes into the stage 1 `Files` list (as `migrations/upgrade-<from>-<to>.sh`). It stays there as
long as `<from>` is in `releases` of `system/upgrade-data`: a server several releases behind needs every step in between.
The rules for writing one are in [docs/RELEASING.md](../../docs/RELEASING.md#migrations).
