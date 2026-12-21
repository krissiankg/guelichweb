// pm2 processes for the VPS (started/reloaded by deploy/vps/deploy.sh).
// Secrets live in /www/wwwroot/guelichweb.online/shared/.env (never in git).
// Two Node 22 processes behind nginx (ports 3030 and 3032), restarted one after the other.
const fs = require("node:fs");
const { parseEnv } = require("node:util");

const envFile = "/www/wwwroot/guelichweb.online/shared/.env";
const secrets = fs.existsSync(envFile) ? parseEnv(fs.readFileSync(envFile, "utf8")) : {};

const app = (name, port) => ({
  name,
  cwd: "/www/wwwroot/guelichweb.online/current",
  script: "/www/wwwroot/guelichweb.online/current/server.js",
  interpreter: "/opt/node22/bin/node",
  exec_mode: "fork",
  max_memory_restart: "700M",
  kill_timeout: 8000,
  env: { ...secrets, NODE_ENV: "production", HOSTNAME: "127.0.0.1", PORT: String(port) },
});

module.exports = { apps: [app("guelichweb-a", 3030), app("guelichweb-b", 3032)] };
