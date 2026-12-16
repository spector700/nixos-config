_: {
  flake.aspects.netbird-server.nixos =
    {
      config,
      lib,
      ...
    }:
    let
      inherit (lib)
        mkIf
        optional
        ;

      placeholders = config.sops.placeholder;
      inherit (placeholders) domain;
      url = "https://${domain}";
      templatePath = name: config.sops.templates.${name}.path;
      router = rule: service: priority: {
        inherit rule service priority;
        entryPoints = [ "websecure" ];
        tls.certResolver = "letsencrypt";
      };
      hostRule = "Host(`${domain}`)";
      service = address: { loadBalancer.servers = [ { url = address; } ]; };
      sopsUnits = optional config.sops.useSystemdActivation "sops-install-secrets.service";
    in
    {
      config = {
        sops = {
          secrets = {
            domain = { };
            ip = { };
            email = { };
            "netbird/auth-secret" = { };
            "netbird/session-key" = { };
            "netbird/store-key" = { };
            "netbird/proxy-token" = { };
          };

          templates = {
            "netbird-traefik-static.json" = {
              restartUnits = [ "podman-netbird-traefik.service" ];
              content = builtins.toJSON {
                providers.file.filename = "/etc/traefik/dynamic.yaml";
                entryPoints = {
                  web = {
                    address = ":80";
                    http = {
                      aliasHeadersStrategy = "delete";
                      redirections.entryPoint = {
                        to = "websecure";
                        scheme = "https";
                      };
                    };
                  };
                  websecure = {
                    address = ":443";
                    allowACMEByPass = true;
                    http.aliasHeadersStrategy = "delete";
                    transport.respondingTimeouts = {
                      readTimeout = "0s";
                      writeTimeout = "0s";
                      idleTimeout = "0s";
                    };
                  };
                };
                serversTransport.forwardingTimeouts = {
                  responseHeaderTimeout = "0s";
                  idleConnTimeout = "0s";
                };
                certificatesResolvers.letsencrypt.acme = {
                  storage = "/letsencrypt/acme.json";
                  inherit (placeholders) email;
                  tlsChallenge = { };
                };
              };
            };

            "netbird-server.json" = {
              restartUnits = [ "podman-netbird-server.service" ];
              content = builtins.toJSON {
                server = {
                  listenAddress = "127.0.0.1:8081";
                  exposedAddress = "${url}:443";
                  stunPorts = [ 3478 ];
                  metricsPort = 19090;
                  healthcheckAddress = "127.0.0.1:9000";
                  logLevel = "info";
                  logFile = "console";
                  dataDir = "/var/lib/netbird";
                  auth = {
                    issuer = "${url}/oauth2";
                    signKeyRefreshEnabled = true;
                    dashboardRedirectURIs = [
                      "${url}/nb-auth"
                      "${url}/nb-silent-auth"
                    ];
                    cliRedirectURIs = [ "http://localhost:53000/" ];
                  };
                  reverseProxy = {
                    trustedHTTPProxies = [ "127.0.0.1/32" ];
                    trustedPeers = [ "127.0.0.1/32" ];
                  };
                  store = {
                    engine = "sqlite";
                  };
                };
              };
            };

            "netbird-server.env" = {
              restartUnits = [ "podman-netbird-server.service" ];
              content = ''
                NB_AUTH_SECRET=${placeholders."netbird/auth-secret"}
                NB_STORE_ENCRYPTION_KEY=${placeholders."netbird/store-key"}
                NB_IDP_SESSION_COOKIE_ENCRYPTION_KEY=${placeholders."netbird/session-key"}
              '';
            };

            "netbird-dashboard.env" = {
              restartUnits = [ "podman-netbird-dashboard.service" ];
              content = ''
                NETBIRD_MGMT_API_ENDPOINT=${url}
                NETBIRD_MGMT_GRPC_API_ENDPOINT=${url}
                AUTH_AUTHORITY=${url}/oauth2
              '';
            };

            "netbird-traefik.yaml" = {
              restartUnits = [ "podman-netbird-traefik.service" ];
              content = builtins.toJSON {
                http = {
                  routers = {
                    dashboard = router hostRule "dashboard" 1;
                    backend =
                      router
                        "${hostRule} && (PathPrefix(`/relay`) || PathPrefix(`/ws-proxy/`) || PathPrefix(`/api`) || PathPrefix(`/oauth2`))"
                        "server"
                        100;
                    grpc =
                      router
                        "${hostRule} && (PathPrefix(`/signalexchange.SignalExchange/`) || PathPrefix(`/management.ManagementService/`) || PathPrefix(`/management.ProxyService/`))"
                        "grpc"
                        100;
                  };

                  services = {
                    dashboard = service "http://127.0.0.1:8080";
                    server = service "http://127.0.0.1:8081";
                    grpc = service "h2c://127.0.0.1:8081";
                  };
                };

                tcp = {
                  routers.netbird-proxy = {
                    rule = "HostSNI(`*`) && !HostSNI(`${domain}`)";
                    entryPoints = [ "websecure" ];
                    service = "netbird-proxy";
                    tls.passthrough = true;
                  };
                  serversTransports.pp-v2.proxyProtocol.version = 2;
                  services.netbird-proxy.loadBalancer = {
                    servers = [ { address = "127.0.0.1:8443"; } ];
                    serversTransport = "pp-v2";
                  };
                };
              };
            };

            "netbird-proxy.env" = {
              restartUnits = [ "podman-netbird-proxy.service" ];
              content = ''
                NB_PROXY_DOMAIN=${domain}
                NB_PROXY_EXTERNAL_IP_MAP=${placeholders.ip}
                NB_PROXY_TOKEN=${placeholders."netbird/proxy-token"}
              '';
            };
          };
        };

        virtualisation = {
          podman.enable = true;
          oci-containers = {
            backend = "podman";
            containers = {
              netbird-server = {
                image = "docker.io/netbirdio/netbird-server:latest";
                pull = "always";
                extraOptions = [ "--network=host" ];
                environmentFiles = [ (templatePath "netbird-server.env") ];
                volumes = [
                  "/persist/netbird/data:/var/lib/netbird"
                  "${templatePath "netbird-server.json"}:/etc/netbird/config.yaml:ro"
                ];
                cmd = [
                  "--config"
                  "/etc/netbird/config.yaml"
                ];
              };

              netbird-dashboard = {
                image = "docker.io/netbirdio/dashboard:latest";
                pull = "always";
                ports = [ "127.0.0.1:8080:80" ];
                environmentFiles = [ (templatePath "netbird-dashboard.env") ];
                environment = {
                  AUTH_AUDIENCE = "netbird-dashboard";
                  AUTH_CLIENT_ID = "netbird-dashboard";
                  AUTH_CLIENT_SECRET = "";
                  USE_AUTH0 = "false";
                  AUTH_SUPPORTED_SCOPES = "openid profile email groups";
                  AUTH_REDIRECT_URI = "/nb-auth";
                  AUTH_SILENT_REDIRECT_URI = "/nb-silent-auth";
                  NGINX_SSL_PORT = "443";
                  LETSENCRYPT_DOMAIN = "none";
                };
              };

              netbird-traefik = {
                image = "docker.io/library/traefik:latest";
                pull = "always";
                extraOptions = [ "--network=host" ];
                volumes = [
                  "${templatePath "netbird-traefik-static.json"}:/etc/traefik/traefik.json:ro"
                  "${templatePath "netbird-traefik.yaml"}:/etc/traefik/dynamic.yaml:ro"
                  "/persist/netbird/traefik:/letsencrypt"
                ];
                cmd = [ "--configFile=/etc/traefik/traefik.json" ];
              };

              netbird-proxy = {
                image = "docker.io/netbirdio/reverse-proxy:latest";
                pull = "always";
                extraOptions = [ "--network=host" ];
                environmentFiles = [ (templatePath "netbird-proxy.env") ];
                environment = {
                  NB_PROXY_MANAGEMENT_ADDRESS = "http://127.0.0.1:8081";
                  NB_PROXY_ALLOW_INSECURE = "true";
                  NB_PROXY_PRIVATE = "true";
                  NB_PROXY_ADDRESS = "127.0.0.1:8443";
                  NB_PROXY_CERTIFICATE_DIRECTORY = "/certs";
                  NB_PROXY_ACME_CERTIFICATES = "true";
                  NB_PROXY_ACME_CHALLENGE_TYPE = "tls-alpn-01";
                  NB_PROXY_FORWARDED_PROTO = "https";
                  NB_PROXY_PROXY_PROTOCOL = "true";
                  NB_PROXY_TRUSTED_PROXIES = "127.0.0.1";
                  NB_PROXY_HEALTH_ADDRESS = "127.0.0.1:18080";
                  NB_PROXY_WG_PORT = "51820";
                };
                volumes = [ "/persist/netbird/proxy-certs:/certs" ];
              };
            };
          };
        };

        environment.persistence."/persist".directories = mkIf config.modules.boot.impermanence.enable [
          "/var/lib/containers"
        ];

        systemd = {
          tmpfiles.rules = [
            "d /persist/netbird 0700 root root -"
            "d /persist/netbird/data 0700 root root -"
            "d /persist/netbird/traefik 0700 root root -"
            "d /persist/netbird/proxy-certs 0700 1000 1000 -"
          ];
          services = {
            podman-netbird-server = {
              after = sopsUnits;
              requires = sopsUnits;
              unitConfig.RequiresMountsFor = [
                "/persist/netbird"
                "/var/lib/containers"
              ];
            };
            podman-netbird-dashboard = {
              after = sopsUnits;
              requires = sopsUnits;
              unitConfig.RequiresMountsFor = [ "/var/lib/containers" ];
            };
            podman-netbird-traefik = {
              after = sopsUnits;
              requires = sopsUnits;
              unitConfig.RequiresMountsFor = [
                "/persist/netbird"
                "/var/lib/containers"
              ];
            };
            podman-netbird-proxy = {
              after = sopsUnits ++ [ "podman-netbird-server.service" ];
              requires = sopsUnits ++ [ "podman-netbird-server.service" ];
              unitConfig.RequiresMountsFor = [
                "/persist/netbird"
                "/var/lib/containers"
              ];
            };
          };
        };

        networking.firewall = {
          allowedTCPPorts = [
            80
            443
          ];
          allowedUDPPorts = [
            3478
          ];
        };
      };
    };
}
