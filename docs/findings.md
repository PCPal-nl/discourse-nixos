# From Discourse 2026.10 to 2026.12 on NixOS: what we ran into

Everything here was found while building and testing, on `x86_64-linux` with nixpkgs `nixos-26.11`. Versions: Discourse
2026.10.3 (nixpkgs), 2026.10.4 and 2026.12.0; Ruby 4.0.10.

## 1. `discourse.conf` is no longer allowed

Until 2026.10 Discourse read its global settings from `config/discourse.conf`, with environment variables as the alternative.
[discourse/discourse#46317](https://github.com/discourse/discourse/pull/46317) (17 November 2026, first released in 2026.11.0)
removed the file. If it exists, Discourse stops at start-up:

> …/config/discourse.conf is not supported. Move its settings to DISCOURSE_* env vars and delete it.

The defaults moved from `config/discourse_defaults.conf` to `config/global_settings.yml`.

The module in nixpkgs generates that file in `preStart` and fills in secrets with `replace-secret`. Our module generates a small
shell file instead. It exports every setting as `DISCOURSE_<NAME>` and reads secrets from their files when it is sourced:

```sh
export DISCOURSE_HOSTNAME=forum.example.com
DISCOURSE_SECRET_KEY_BASE="$(</run/keys/secret-key-base)"
export DISCOURSE_SECRET_KEY_BASE
```

* **The command line tools need it too.** `discourse-rake`, `discourse-console` and `script/discourse` used to pick up their
  settings from the file. Without the variables they silently use the defaults. All wrappers now source the same file as the
  service.
* **`null` now means "not set".** The upstream default applies. For all settings that the module sets to `null`, the upstream
  default is empty as well, so nothing changes in practice.
* **Secrets are in the environment of the Discourse processes**, readable for root and the `discourse` user. That is also how
  the official Docker image works. They are not in the Nix store.

Settings that the module still had, but that no longer exist upstream: `db_timeout`, `enable_js_error_reporting` and
`preload_link_header`.

## 2. Ruby 4.0 is required

The `Gemfile` went from `">= 3.4", "< 4.1"` to `"~> 4.0.0"`. Changing `ruby_3_4` to `ruby_4_0` in the package was enough. All gems
with native extensions built without extra patches.

## 3. `bundix` writes the wrong hash for some gems

This one cost us a build and could cost you more. Ten gems have precompiled variants per platform (`nokogiri`, `pg`, `ffi`,
`sqlite3`, `google-protobuf`, `libv8-node`, `sass-embedded`, `tiktoken_ruby`, `tokenizers`, `wasmtime`). For exactly those ten,
`bundix` 2.5.2 wrote a hash that did not match the source gem.

`Gemfile.lock` has a `CHECKSUMS` section, so this can be checked, and repaired, without downloading anything:

```console
$ python3 scripts/check-gemset.py --fix pkgs/discourse/rubyEnv
296 checked, 10 mismatch (fixed), 1 without checksum: raindrops 0.20.1 (not a rubygems.org gem)
```

It also proves that what Nix downloads is what the Discourse developers locked. Worth doing after every update.

## 4. Two bundlers get in each other's way

`nix-shell -p bundix bundler ruby_4_0` gives you Bundler 2.7 next to the Bundler 4.0 that comes with Ruby 4.0. `bundle lock
--add-platform ruby` then reports success while the platform is not added. What works is using only Ruby's own Bundler, with
`BUNDLE_FORCE_RUBY_PLATFORM=true`. See the recipe below.

## 5. `quick_racer` brings in Wasmtime

Since 2026.10.4 Discourse depends on `quick_racer`, which depends on the `wasmtime` gem. Building that from source means building
Wasmtime with Rust. We use the precompiled gem from rubygems.org, with the checksum from `Gemfile.lock`, and `autoPatchelfHook`.
For nixpkgs a source build would be the better solution.

## 6. The start script that fails without a word

After removing the `discourse.conf` lines from `preStart`, the service stopped within a second. No error, nothing in the journal.

`preStart` runs a few commands in a subshell with `errexit`. The first is `utils.genJqSecretsReplacementSnippet`, and that ends
with:

```sh
(( ! inherit_errexit_enabled )) && shopt -u inherit_errexit
```

If `inherit_errexit` was already on, that line returns 1. Normally something follows it and nobody notices. We had removed
exactly what followed, so 1 became the result of the subshell and `errexit` ended the script. A final `true` fixes it.

If a unit of yours stops silently: `bash -x` on the script from `ExecStartPre=` shows the last command.

## 7. Image processing

ImageMagick is gone since 2026.10.4; libvips does everything.

* `optimize-image-fix.patch` (for the ImageMagick policy) can go, and so can `imagemagick` in the runtime dependencies.
* `vips-socket-path.patch` can go. The socket used to live at a path longer than the 108 bytes that Linux allows for a Unix
  socket. It is now `tmp/vips/sock`, which makes 93 characters including the store path. Through the existing `tmp` symlink it ends
  up in `/var/lib/discourse/tmp`.
* `voice-plugin-assets.patch` was already unused in nixpkgs.

The other patches from nixpkgs still apply.

## 8. Smaller things

* The `migrations` gems (path dependencies) left the `Gemfile`, so `gemset.nix` is a plain attribute set again, not a function.
* The configuration for the web server is `config/pitchfork.conf.rb`. The launcher still accepts the old name
  `unicorn.conf.rb`, but we use the real one.
* `mini_racer_single_threaded` is still set to `false`, as in nixpkgs, because of
  [rubyjs/mini_racer#422](https://github.com/rubyjs/mini_racer/issues/422).
* `pnpm` 12.9 from nixpkgs works, although `package.json` asks for 12.29.
* 2026.12 has 52 core migrations that 2026.10.4 does not have. They only go forward.

## 9. The module works, but the system does not build

Our upgrade test passed and the real server still refused to build:

> RedirectsError: Keys of the redirects mapping must correspond to some identifier in the source.

The NixOS manual has a chapter about Discourse, which comes in through `meta.doc` of the module. We had left that line out of our
copy. The manual keeps a list of all its headings (`redirects.json`), notices that the chapter is missing and stops, and with it
the whole system. VM tests do not build the manual, so they do not catch this. The module now points to the chapter in nixpkgs,
and `tests/system.nix` builds a complete system.

This goes for every module you replace through `disabledModules`: keep its `meta.doc`.

## Making the next update

1. In `pkgs/discourse/default.nix`: set `version`, and the source hash.
   `nix-prefetch-url --unpack https://github.com/discourse/discourse/archive/refs/tags/v<version>.tar.gz`, then
   `nix-hash --to-sri --type sha256 <hash>`.
2. Take `Gemfile` and `Gemfile.lock` from the release and run, in `rubyEnv/`:

   ```console
   $ nix-shell -p bundix ruby_4_0 git
   $ export BUNDLE_FORCE_RUBY_PLATFORM=true
   $ bundle lock
   $ bundle lock --remove-platform x86_64-linux
   $ bundle lock --remove-platform aarch64-linux
   $ bundix
   $ python3 ../../../scripts/check-gemset.py --fix .
   ```

   Make sure `bundle -v` shows the version that comes with Ruby.
3. Empty the hashes that depend on versions and let Nix tell you the new ones: `pnpmDeps`, `cargoDeps` of `tiktoken_ruby` and
   `tokenizers`, and both `dart-…-hash` values if `sass-embedded` changed.
4. Compare `config/global_settings.yml` with the previous release, for settings that came or went.
5. Check whether the patches still apply. If one fails, look at why before you delete it.
6. Run `nix-build tests/system.nix` and `nix-build tests/upgrade.nix`.

## Release calendar

From [releases.discourse.org](https://releases.discourse.org/), 23 December 2026:

| Series | Security fixes until |
| --- | --- |
| 2026.7 (ESR) | 30 March 2027 |
| 2026.10 | 22 December 2026 (ended) |
| 2026.11 | 26 January 2027 |
| 2026.12 | 23 February 2027 |
| 2027.1 (next ESR, planned for 26 January 2027) | 28 September 2027 |

An ESR (Extended Support Release) gets fixes for about eight months. For a server you do not want to touch every month, 2027.1 is
the one to aim for.
