# Interim HTTPS on the iBorcuha VDS

The public origin is `https://62.217.182.252`. The iOS API base is `https://62.217.182.252/api/v1`. Nginx serves ACME HTTP challenges from its webroot and redirects other HTTP requests to HTTPS. It proxies HTTPS to the backend on `127.0.0.1:3100`. The backend health endpoint is `/healthz`. A reverse-proxy connection failure returns a JSON 503 response. PostgreSQL listens on loopback.

| Setting | Location |
| --- | --- |
| Nginx virtual host | `/etc/nginx/sites-available/iborcuha-ip` |
| ACME webroot | `/var/www/iborcuha-acme` |
| Certbot 5.10.0 | `/opt/iborcuha-certbot/bin/certbot` |
| Certificate lineage | `/etc/letsencrypt/live/62.217.182.252/` |
| Renewal service and timer | `iborcuha-certbot-renew.service`, `iborcuha-certbot-renew.timer` |
| Nginx reload hook | `/etc/letsencrypt/renewal-hooks/deploy/20-iborcuha-reload-nginx` |

The timer checks every four hours with up to ten minutes of jitter. The deploy hook validates and reloads Nginx after renewal. The first certificate contains the public IPv4 address in its subject alternative name. It expires on 12 December 2026 at 17:04:51 UTC. Let's Encrypt requires its short-lived profile for IP certificates. The ACME account was registered without an email address while contact details were pending. [Let's Encrypt IP certificate instructions](https://letsencrypt.org/2026/03/11/shorter-certs-certbot)

Check certificate renewal and delivery from the VDS:

~~~sh
systemctl list-timers iborcuha-certbot-renew.timer
journalctl -u iborcuha-certbot-renew.service -n 25 --no-pager
/opt/iborcuha-certbot/bin/certbot renew --cert-name 62.217.182.252 --dry-run --run-deploy-hooks
~~~

Verify the public chain and health response from a separate machine:

~~~sh
curl -i --max-time 10 https://62.217.182.252/healthz
openssl s_client -connect 62.217.182.252:443 </dev/null 2>/dev/null |
  openssl x509 -noout -dates -issuer -ext subjectAltName
~~~
