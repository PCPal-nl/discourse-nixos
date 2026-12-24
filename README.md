# Discourse 2026.12 on NixOS

A Discourse package and NixOS module for people who do not want to wait for nixpkgs.

When this was made (23 December 2026) nixpkgs, on every branch, shipped Discourse 2026.10.3. The 2026.10 series reached its
end of life on 22 December 2026, so it no longer gets security fixes. Newer versions need more than a new version number:
since 2026.11 Discourse refuses to start with the `discourse.conf` that the NixOS module writes, and it requires Ruby 4.0.

This repository contains the package and module from nixpkgs (`release-26.11`) with the changes that 2026.12 needs, an
upgrade test, and [notes on everything we ran into](docs/findings.md).

**Once nixpkgs has a newer version than this repository, go back to nixpkgs.** This is a bridge, not a fork.

**AI disclosure:** the changes, tests and notes in this repository were written with an AI assistant (Claude Opus 5.6). The tests
listed under [What has been tested](#what-has-been-tested) were actually run.

## Use it

With flakes:

```nix
{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
  inputs.discourse-nixos.url = "github:PCPal-nl/discourse-nixos";
  inputs.discourse-nixos.inputs.nixpkgs.follows = "nixpkgs";

  outputs = { nixpkgs, discourse-nixos, ... }: {
    nixosConfigurations.forum = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        discourse-nixos.nixosModules.default
        ./configuration.nix
      ];
    };
  };
}
```

Without flakes, put a copy of this repository next to your configuration:

```nix
{ imports = [ ./discourse-nixos/modules ]; }
```

Both replace the module from nixpkgs and set `pkgs.discourse` to this package. Your existing `services.discourse` options
keep working, with these differences:

| Option | Difference |
| --- | --- |
| `backendSettings` | Become `DISCOURSE_*` environment variables. `{ _secret = "/path"; }` reads a value from a file at start. |
| `backendSettings.db_timeout`, `enable_js_error_reporting`, `preload_link_header` | Gone upstream. Remove them if you set them. |
| `discourse-cli` | New command for `script/discourse`: `sudo -u discourse discourse-cli backup`. |

Do you patch `/run/discourse/config/discourse.conf` yourself, for example in `preStart`? That has to go: Discourse will not
start while the file exists. Use `_secret` instead.

## Before you upgrade

Database migrations only go forward. Going back means restoring a database dump **and** switching to the old generation.

```console
# umask 077
# sudo -u postgres pg_dump -Fc discourse > /root/discourse-before-2026.12.dump
```

To go back: `systemctl stop discourse`, recreate the database, `pg_restore` the dump, then switch to the old generation.
We tested the restore: 2026.10.4 worked again afterwards. Do not count on switching back to the previous generation without
restoring; see [going back](docs/findings.md#12-going-back).

## What has been tested

| | |
| --- | --- |
| A real forum | our own small forum (PostgreSQL 18, 3 GiB of memory, 80 MB database dump) went from 2026.10.4 to 2026.12.0 on 24 December 2026; it was offline for less than four minutes, and came back with no failed units and its themes loading |
| Upgrade 2026.10.3 (nixpkgs) → 2026.12.0, PostgreSQL 15 | VM test passed (`tests/upgrade.nix`); the switch took about 85 seconds on an empty forum |
| Upgrade 2026.10.4 → 2026.12.0, PostgreSQL 18, one extra plugin | VM test passed; the switch took 80 to 100 seconds on an empty forum |
| The same upgrade in a VM with 3 GiB of memory, themes installed | passed, nothing was killed for lack of memory |
| Complete system, including the NixOS manual | builds (`tests/system.nix`), also [with 3.3 GiB of memory](docs/findings.md#13-how-much-memory-the-build-needs) |
| Going back to 2026.10.4 by restoring the database dump | worked on a nearly empty forum |
| Posts, password login check, settings, uploads and thumbnails (PNG, WebP, GIF), Markdown, backup, restart | part of the tests above |
| Topic list and a topic page in headless Chromium, on the PostgreSQL 18 setup | rendered, no errors in the console |
| Custom themes and theme components | five popular ones (Air, Modern Category + Group Boxes, Clickable Topic, Category Banners, Google Fonts) still worked after 2026.10.4 → 2026.12.0 in headless Chromium, not logged in; others not tested. [Details](docs/findings.md#10-themes) |
| `aarch64-linux` | not tested |
| The optional plugins in `pkgs/discourse/plugins` | not tested with 2026.12 |
| Incoming mail (`mail.incoming`) | not tested |
| Math formulas (the bundled `discourse-math` plugin) | **do not work**, as in nixpkgs. [Details](docs/findings.md#14-math-formulas-do-not-render) |

The tests with themes, little memory and a restored database were one-off runs. They are not part of `tests/`.

Run the tests yourself (the upgrade test needs KVM and 4 GiB of memory):

```console
$ nix-build tests/system.nix
$ nix-build tests/upgrade.nix
```

## Updating to a newer release

See ["Making the next update"](docs/findings.md#making-the-next-update).

## License

The Nix code comes from [nixpkgs](https://github.com/NixOS/nixpkgs) and is available under the [MIT license](LICENSE), and so
are our changes. The `.patch` files change Discourse, which is licensed under the GPL, version 2 or later. This project is not
affiliated with NixOS or with Civilized Discourse Construction Kit.
