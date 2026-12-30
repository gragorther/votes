{
  description = "lemvotes";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    #nixpkgs.url = "github:nixos/nixpkgs/nixos-25.11";
  };

  outputs =
    {
      self,
      nixpkgs,
    }:
    let
      systems = [
        "x86_64-linux"
        # "aarch64-linux"
        # "x86_64-darwin"
        "aarch64-darwin"
      ];

      nodejsVersion = "nodejs_24";
      pnpmVersion = "pnpm_10";

      # to pin a specific nodejs version
      # overlay_nodejs = final: prev: {
      #   nodejs_24 = prev.nodejs_24.overrideAttrs (old: rec {
      #     version = "24.12.0";
      #     src = final.fetchurl {
      #       url = "https://nodejs.org/dist/v${version}/node-v${version}.tar.xz";
      #       hash = "sha256-bT6JGgFrkPbGoZ6ly8nJDFfu+RmGcLqT8E+oKvAldK4=";
      #     };
      #   });
      # };

      forEachSystem = nixpkgs.lib.genAttrs systems;

      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          # overlays = [ overlay_nodejs ];
        };
      nixosModule =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          cfg = config.services.lemvotes;
        in
        {
          options.services.lemvotes = {
            enable = lib.mkEnableOption "Lemvotes";

            package = lib.mkOption {
              type = lib.types.package;
              default = self.packages.${pkgs.system}.default;
              description = "The Lemvotes package to run.";
            };

            host = lib.mkOption {
              type = lib.types.str;
              default = "127.0.0.1";
              description = "Address on which Lemvotes listens.";
            };

            port = lib.mkOption {
              type = lib.types.port;
              default = 3000;
              description = "Port on which Lemvotes listens.";
            };

            environment = lib.mkOption {
              type = lib.types.attrsOf lib.types.str;
              default = { };
              description = "Environment variables passed to Lemvotes.";
            };

            environmentFiles = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              description = "Files containing environment variables.";
            };

          };

          config = lib.mkIf cfg.enable {
            systemd.services.lemvotes = {
              description = "Lemvotes";
              wantedBy = [ "multi-user.target" ];
              after = [
                "network.target"
                "postgresql.target"
              ];
              requires = [ "postgresql.target" ];
              environment = {
                PUBLIC_EXCLUDED_INSTANCES = "asdf,asdf";
              }
              // cfg.environment
              // {
                HOST = cfg.host;
                PORT = toString cfg.port;
                NODE_ENV = "production";
              };

              serviceConfig = {
                ExecStart = "${cfg.package}/bin/simple";

                Restart = "on-failure";
                RestartSec = "5s";

                DynamicUser = false;
                User = "lemvotes";
                Group = "lemvotes";
                NoNewPrivileges = true;
                PrivateTmp = true;

                EnvironmentFile = cfg.environmentFiles;
              };
            };
          };
        };
      mkPackage =
        pkgs:
        let
          nodejs = pkgs.${nodejsVersion};
          pnpm = pkgs.${pnpmVersion};
          prisma-engines = pkgs.prisma-engines_6;
        in
        pkgs.stdenv.mkDerivation {
          env = {
            PRISMA_SCHEMA_ENGINE_BINARY = "${prisma-engines}/bin/schema-engine";
            PRISMA_QUERY_ENGINE_BINARY = "${prisma-engines}/bin/query-engine";
            PRISMA_QUERY_ENGINE_LIBRARY = "${prisma-engines}/lib/libquery_engine.node";
            PRISMA_FMT_BINARY = "${prisma-engines}/bin/prisma-fmt";

            PRISMA_ENGINES_CHECKSUM_IGNORE_MISSING = "1";
          };
          pname = "lemvotes";
          version = self.rev or self.dirtyRev or "dev";

          src = ./.;
          pnpmDeps = pkgs.fetchPnpmDeps {
            pname = "lemvotes-deps";
            version = self.rev or self.dirtyRev or "dev";
            src = ./.;
            hash = "sha256-lKTyN3dVUw/OzClsQ5JWJFQtQ839pWy86YHzfzxtG5A=";
            pnpm = pnpm;
            fetcherVersion = 3;
          };

          nativeBuildInputs = [
            nodejs
            pnpm
            pkgs.pnpmConfigHook

          ];
          buildPhase = ''
            runHook preBuild

            pnpm exec prisma generate
            pnpm build

            runHook postBuild
          '';

          installPhase = ''
            runHook preInstall

            # Remove development dependencies
            pnpm prune --prod

            mkdir -p "$out/app"
            cp -r build/. "$out/app/"
            cp package.json "$out/app/"
            cp -r node_modules "$out/app/"

            mkdir -p "$out/bin"
            cat > "$out/bin/simple" <<EOF
            #!/usr/bin/env bash
            cd "$out/app"

            export PRISMA_QUERY_ENGINE_LIBRARY="${prisma-engines}/lib/libquery_engine.node"

            exec ${nodejs}/bin/node "$out/app/index.js"
            EOF
            chmod +x "$out/bin/simple"

            runHook postInstall
          '';

          meta = {
            description = "lemvotes";
            maintainers = [ ];
          };
        };
    in
    {
      nixosModules.default = nixosModule;
      # nix build
      # nix run
      packages = forEachSystem (
        system:
        let
          pkgs = pkgsFor system;
        in
        {
          default = mkPackage pkgs;
        }
      );

      apps = forEachSystem (
        system:
        let
          pkgs = pkgsFor system;
          pkg = mkPackage pkgs;
        in
        {
          default = {
            type = "app";
            program = "${pkg}/bin/simple";
          };
        }
      );

      # nix develop
      devShells = forEachSystem (
        system:
        let
          pkgs = pkgsFor system;
          nodejs = pkgs.${nodejsVersion};
          pnpm = pkgs.${pnpmVersion};
          prisma-engines = pkgs.prisma-engines_6;
        in
        {
          default = pkgs.mkShell {
            packages = [
              nodejs
              pnpm
              pkgs.openssl
              prisma-engines
            ];

            shellHook = ''
              export PKG_CONFIG_PATH="${pkgs.openssl.dev}/lib/pkgconfig"

              export PRISMA_SCHEMA_ENGINE_BINARY="${prisma-engines}/bin/schema-engine"
              export PRISMA_QUERY_ENGINE_BINARY="${prisma-engines}/bin/query-engine"
              export PRISMA_QUERY_ENGINE_LIBRARY="${prisma-engines}/lib/libquery_engine.node"
              export PRISMA_FMT_BINARY="${prisma-engines}/bin/prisma-fmt"

              export PRISMA_ENGINES_CHECKSUM_IGNORE_MISSING=1

              echo "node $(node --version)"
              echo "pnpm $(pnpm --version)"
            '';
          };
        }
      );
    };
}
