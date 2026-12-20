# Chronos

[ILSC-Chronos](https://github.com/Input-BDF/ILSC-Chronos) merges several CalDAV
calendars into a single public one, normalising titles and adding icons on the
way. It has no web interface and opens no ports — it only talks outbound to the
calendar servers.

## Instances

Chronos syncs any number of **source** calendars into exactly **one** target
calendar. A second instance is therefore only needed for a second target
([upstream #8](https://github.com/Input-BDF/ILSC-Chronos/issues/8) tracks
multi-target support; it is not implemented).

Each instance `<name>` gets its own unit `chronos-<name>.service`, calendar
configuration `/run/secrets/rendered/chronos-<name>-calendars.json`, state
directory `/var/lib/chronos-<name>` and log directory `/var/log/chronos-<name>`.

Per-instance options are `settings`, `timezone`, `interval`, `range.min`,
`range.max`, `logLevel` and `appId`; see the option descriptions in
`default.nix`.

## Clubs

The usual way to add a calendar is an entry in `profiles.chronos.clubs`
(`clubs.nix`). Each one becomes an instance with its own target calendar:

```nix
profiles.chronos.clubs = [{
  name = "ilsc";
  sourceDav = "https://cloud.example.org/remote.php/dav/public-calendars/<token>/";
  publicCalendar = "Programm";  # display name; omit for sources with a login
  prefix = "ILSC e.V.";         # optional, see below
  tags = [ "ILSC" ];            # default: [ prefix ], or [ ] without one
  color = "cornflowerblue";
}];
```

Without `prefix`, titles reach the target as they are, and without icons:
Chronos only adds those together with a prefix. Either way it drops everything
up to the first `|` of a source title, taking it for an old prefix, so
"Konzert | Band" arrives as "Band".

The secrets are declared automatically and only need values in the host's
`secrets.yaml`:

- `chronos-target-user`, `chronos-target-passwd`: shared by all clubs
- `chronos-<name>-target-calendar`: display name of the target calendar
- `chronos-<name>-source-calendar`, `-source-user`, `-source-passwd`: only
  without `publicCalendar`. Such sources are also written to, see below.

For anything beyond that, define `profiles.chronos.instances` directly.

## Calendar configuration

`settings` is the `calendars.json` Chronos reads, written as Nix. It is
rendered through `sops.templates`, which means the sync behaviour stays
reviewable in this repository while credentials never touch the Nix store:

```nix
profiles.chronos.instances.ilsc.settings = {
  calendars = [{
    cal_primary = "https://cloud.example.org/remote.php/dav";
    cal_name = config.sops.placeholder."chronos-ilsc-source-calendar";
    cal_user = config.sops.placeholder."chronos-ilsc-user";
    cal_passwd = config.sops.placeholder."chronos-ilsc-passwd";
    time_zone = "Europe/Berlin";
    title_prefix = "ILSC";
    tags = [ "ILSC" ];
  }];

  target = {
    cal_primary = "https://cloud.example.org/remote.php/dav";
    cal_name = config.sops.placeholder."chronos-ilsc-target-calendar";
    cal_user = config.sops.placeholder."chronos-ilsc-user";
    cal_passwd = config.sops.placeholder."chronos-ilsc-passwd";
    time_zone = "Europe/Berlin";
  };
};
```

Anything referenced through `config.sops.placeholder."<secret>"` must be
declared as a `sops.secrets` entry on the host. Those secrets are never read by
the service itself — sops-nix substitutes them into the rendered file, which is
the only thing Chronos opens. Writing a credential as a literal instead would
publish it in the world-readable Nix store.

Only the keys `calendars`, `target` and `icons` are read; `icons` defaults to
the set in `default.nix`. `target` is mandatory and enforced by an assertion.

> Upstream's `src/config/calendars.json_default` has a trailing comma and is
> not valid JSON — do not use it as a copy-paste source when looking up fields.

### Source fields

| Field | Effect |
| --- | --- |
| `cal_primary` | DAV base URL. If it contains `.ics` or `?export`, the calendar is downloaded as an ICS file instead and `cal_user`/`cal_passwd` are unused. |
| `cal_name` | Calendar name. For ICS sources this must match the file's `X-WR-CALNAME` exactly, otherwise the source is skipped with an error. |
| `title_prefix` | Prefix for the event title in the target, rendered as `<icons> <prefix>`. |
| `tags` | Categories added to the target event. |
| `tags_excluded` | Events whose categories match any of these are skipped (case-insensitive). |
| `exclude_event_by_strings_in_summary` | Events whose title contains any of these substrings are skipped (case-insensitive). |
| `ignore_planned` | Skip events with status `TENTATIVE`. |
| `ignore_descriptions` | Do not copy descriptions into the target. |
| `force_time`, `force_start`, `force_end` | Give all-day events a fixed time. Ignored for multi-day events. |
| `default_location` | Used only when the event has no location of its own. |
| `color` | Colour of the event in the target. |
| `sanitize.stati`, `sanitize.source_icons` | **Write back to the source calendar** — see below. |
| `sanitize.target_icons` | Affects the target calendar only. |

Events with `CLASS` other than `PUBLIC` are always skipped, as are events
beyond `range.max` days ahead.

## Two things that will bite you

**`sanitize.stati` and `sanitize.source_icons` modify the source calendar.**
Chronos rewrites event titles and statuses in place to normalise them. If two
instances read the same source calendar, both write to it — enable these in at
most one of them.

**Never change `appId` for an instance that already populated a target.**
Chronos stamps every event it creates with `X-ILSC-ORIGIN` and compares that
against the configured `appId` to recognise its own events. Change it and every
event created so far is orphaned: never updated, never deleted, and duplicated
on the next run. The default `Chronos` is shared by all instances, which is
safe because they write to different targets.

## Operations

```
systemctl status chronos-<name>
journalctl -fu chronos-<name>
```

Chronos additionally keeps a rotating log in `/var/log/chronos-<name>`.
Changing `settings` or any referenced secret restarts the instance.

If the journal shows `maximum number of running instances reached`, a sync run
takes longer than `interval` and runs are being skipped — raise `interval`, or
stagger instances that hit the same calendar server. Nextcloud sources should
use app passwords, otherwise the session overview fills up with Chronos logins.

## Updating

Bump `rev` and `hash` in `package.nix`. The two `postPatch` additions to
`pyproject.toml` work around upstream shipping neither a console script nor a
package-data declaration for `_logging_settings.json`; check whether they are
still needed.
