# Upgrade test: a forum running the Discourse from nixpkgs is switched to this package and module, keeping its database.
#
#   nix build .#checks.x86_64-linux.upgrade -L          or          nix-build tests/upgrade.nix
#
# Needs KVM and about 4 GiB of memory. The first run also builds Discourse, which takes a while.
{
  nixpkgs ? <nixpkgs>,
  system ? pkgs.stdenv.hostPlatform.system or builtins.currentSystem,
  pkgs ? null,
}:
let
  stock = import nixpkgs { inherit system; };

  common =
    { lib, pkgs, ... }:
    {
      virtualisation = {
        memorySize = 3584;
        cores = 4;
        diskSize = 10240;
      };
      system.switch.enable = lib.mkForce true;
      networking.hostName = lib.mkForce "forum";
      environment.systemPackages = [ pkgs.imagemagick ];
      services.postgresql.package = pkgs.postgresql_15;
      # World-readable test key. Do not copy this to a real server.
      environment.etc."discourse-secret-key-base".text =
        "381f4ac6d8f5e49d804dae72aa9c046431d2f34c656a705c41cd52fed9b4f6f76f51549f0b55db3b8b0dded7a00d6a381ebe9a4367d2d44f5e743af6628b4d42";
      services.discourse = {
        enable = true;
        hostname = "forum.example.com";
        enableACME = false;
        secretKeyBaseFile = "/etc/discourse-secret-key-base";
        admin.skipCreate = true;
        backendSettings.max_reqs_per_ip_per_minute = 321;
      };
    };
in
stock.testers.runNixOSTest {
  name = "discourse-upgrade";
  skipLint = true;

  nodes.forum = common;

  nodes.upgraded =
    { pkgs, ... }:
    {
      disabledModules = [ "services/web-apps/discourse.nix" ];
      imports = [
        common
        ../modules/discourse.nix
      ];
      services.discourse.package = pkgs.callPackage ../pkgs/discourse { };
    };

  testScript =
    { nodes, ... }:
    let
      old = nodes.forum.services.discourse.package;
      new = nodes.upgraded.services.discourse.package;
    in
    ''
      def console(ruby):
          forum.succeed(f"cat > /tmp/in.rb <<'RUBY'\n{ruby}\nRUBY")
          return forum.succeed("cd / && discourse-console < /tmp/in.rb 2>&1")

      def healthy(version):
          forum.wait_for_unit("discourse.service", timeout=1500)
          forum.wait_until_succeeds("curl -sf -H 'Host: forum.example.com' http://127.0.0.1/srv/status", timeout=900)
          html = forum.succeed("curl -s -H 'Host: forum.example.com' http://127.0.0.1/")
          assert f"Discourse {version}" in html, html[:500]

      forum.start()

      with subtest("nixpkgs: ${old.version}"):
          healthy("${old.version}")
          out = console("""
      PostCreator.create!(Discourse.system_user, title: 'A topic from before the upgrade', raw: 'This post has to survive the upgrade.', skip_validations: true)
      puts "RESULT topics=#{Topic.where(title: 'A topic from before the upgrade').count}"
      """)
          assert "RESULT topics=1" in out, out

      with subtest("switch to ${new.version}"):
          forum.succeed("${nodes.upgraded.system.build.toplevel}/bin/switch-to-configuration test >&2", timeout=2400)
          healthy("${new.version}")
          forum.fail("test -e /run/discourse/config/discourse.conf")

      with subtest("data, settings and image processing"):
          forum.succeed("magick -size 900x700 plasma:green-yellow /tmp/a.png && chown discourse /tmp/a.png")
          out = console("""
      topic = Topic.find_by(title: 'A topic from before the upgrade')
      puts "RESULT post=#{topic.first_post.raw}"
      puts "RESULT pending=#{ActiveRecord::Base.connection.pool.migration_context.needs_migration?}"
      puts "RESULT limit=#{GlobalSetting.max_reqs_per_ip_per_minute} host=#{GlobalSetting.hostname}"
      upload = UploadCreator.new(File.open('/tmp/a.png'), 'a.png').create_for(Discourse.system_user.id)
      thumb = OptimizedImage.create_for(upload, 200, 150)
      puts "RESULT image=#{upload.errors.full_messages}#{thumb.width}x#{thumb.height}"
      """)
          for expected in (
              "RESULT post=This post has to survive the upgrade.",
              "RESULT pending=false",
              "RESULT limit=321 host=forum.example.com",
              "RESULT image=[]200x150",
          ):
              assert expected in out, f"missing {expected!r} in {out}"

      with subtest("backup and restart"):
          forum.succeed("cd / && runuser -u discourse -- discourse-cli backup >&2")
          forum.succeed("ls /var/lib/discourse/backups/default/*.tar.gz")
          forum.succeed("systemctl restart discourse")
          healthy("${new.version}")
          forum.fail("systemctl --failed --plain --no-legend | grep .")
    '';
}
