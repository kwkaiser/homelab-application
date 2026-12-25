{
  description = "homelab-application dev shell";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # certbot-dns-cloudflare is marked broken as of nixos-unstable/25.05
    # (see certbot/certbot#10182) but still builds fine on 24.11 - pin just
    # that package to the last known-good revision instead of pinning the
    # whole devshell to it.
    nixpkgs-certbot.url = "github:NixOS/nixpkgs/nixos-24.11";
  };

  outputs =
    { self, nixpkgs, nixpkgs-certbot, ... }:
    let
      lib = nixpkgs.lib;
      eachSystem = lib.genAttrs lib.systems.flakeExposed;
      pkgsFor = system: nixpkgs.legacyPackages.${system};
    in
    {
      devShells = eachSystem (
        system:
        let
          pkgs = pkgsFor system;
          pkgs-certbot = nixpkgs-certbot.legacyPackages.${system};
          certbot-cloudflare = pkgs-certbot.certbot.withPlugins (cps: [ cps.certbot-dns-cloudflare ]);
        in
        {
          default = pkgs.mkShell {
            buildInputs = with pkgs; [
              go-task
              secretspec
              certbot-cloudflare
              yq-go
              jq
              kubernetes-helm
              kubectl
              kubeconform
              uv
            ];
          };
        }
      );
    };
}
