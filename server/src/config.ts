export interface Config {
  environment: "development" | "test" | "production";
  databaseUrl: string;
  publicOrigin: URL;
  secret: Buffer;
  host: string;
  port: number;
  businessTimeZone?: string;
  devMailDirectory?: string;
  smtpUrl?: string;
  mailFrom?: string;
  apns?: { keyPath: string; keyId: string; teamId: string; topic: string };
}

export function configFromEnv(env = process.env): Config {
  const environment = env.NODE_ENV ?? "development";
  if (environment !== "development" && environment !== "test" && environment !== "production") {
    throw new Error("Invalid NODE_ENV");
  }

  const secretText = env.APP_SECRET ?? "";
  if (!/^[\da-f]{64}$/i.test(secretText)) throw new Error("APP_SECRET must contain 32 random bytes in hex");
  if (!env.DATABASE_URL || !env.PUBLIC_ORIGIN) throw new Error("DATABASE_URL and PUBLIC_ORIGIN are required");
  const publicOrigin = new URL(env.PUBLIC_ORIGIN);
  if (!["http:", "https:"].includes(publicOrigin.protocol) || publicOrigin.href !== publicOrigin.origin + "/") {
    throw new Error("PUBLIC_ORIGIN must be an HTTP(S) origin");
  }
  if (environment === "production" && publicOrigin.protocol !== "https:") {
    throw new Error("PUBLIC_ORIGIN must use HTTPS in production");
  }

  if (env.SMTP_URL && !["smtp:", "smtps:"].includes(new URL(env.SMTP_URL).protocol)) {
    throw new Error("SMTP_URL must use smtp:// or smtps://");
  }
  if (env.DEV_MAIL_DIRECTORY && environment === "production") {
    throw new Error("DEV_MAIL_DIRECTORY cannot be used in production");
  }
  const businessTimeZone = env.BUSINESS_TIME_ZONE ?? "Europe/Moscow";
  new Intl.DateTimeFormat("en", { timeZone: businessTimeZone });
  const host = env.HOST ?? "127.0.0.1";
  if ((environment === "production" || env.DEV_MAIL_DIRECTORY) && !["127.0.0.1", "::1", "localhost"].includes(host)) {
    throw new Error("The production API and development mail sink must bind to loopback");
  }
  const port = Number(env.PORT ?? 3100);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error("Invalid PORT");

  const { APNS_KEY_PATH: keyPath, APNS_KEY_ID: keyId, APNS_TEAM_ID: teamId, APNS_TOPIC: topic } = env;
  return {
    environment, databaseUrl: env.DATABASE_URL, publicOrigin, secret: Buffer.from(secretText, "hex"),
    host, port,
    smtpUrl: env.SMTP_URL, mailFrom: env.MAIL_FROM, businessTimeZone,
    devMailDirectory: env.DEV_MAIL_DIRECTORY,
    apns: keyPath && keyId && teamId && topic ? { keyPath, keyId, teamId, topic } : undefined,
  };
}
