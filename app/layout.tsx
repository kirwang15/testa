import type { Metadata, Viewport } from "next";
import { AppHydrationGate } from "@/components/AppHydrationGate";
import { AppLanguageSync } from "@/components/AppLanguageSync";
import { LANGUAGE_BOOTSTRAP_SCRIPT } from "@/lib/language-bootstrap";
import { SERVICE_WORKER_BOOTSTRAP_SCRIPT } from "@/lib/service-worker-bootstrap";
import "./globals.css";

export const metadata: Metadata = {
  title: "Word Trail · 单词冒险",
  description: "适合 3 岁以上全年龄段的纯本地英语词汇学习与快速估算工具。",
  manifest: "/manifest.json",
  applicationName: "Word Trail",
  appleWebApp: {
    capable: true,
    title: "Word Trail",
    statusBarStyle: "default"
  },
  icons: {
    icon: [
      { url: "/icons/icon-192.png", sizes: "192x192", type: "image/png" },
      { url: "/icons/icon-512.png", sizes: "512x512", type: "image/png" }
    ],
    apple: [{ url: "/icons/apple-touch-icon-180.png", sizes: "180x180" }]
  }
};

export const viewport: Viewport = {
  width: "device-width",
  initialScale: 1,
  themeColor: "#18a999"
};

export default function RootLayout({
  children
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="zh-CN" suppressHydrationWarning>
      <head>
        <script dangerouslySetInnerHTML={{ __html: LANGUAGE_BOOTSTRAP_SCRIPT }} />
        {process.env.NODE_ENV === "production" ? (
          <script
            dangerouslySetInnerHTML={{
              __html: SERVICE_WORKER_BOOTSTRAP_SCRIPT
            }}
          />
        ) : null}
      </head>
      <body>
        <AppLanguageSync />
        <AppHydrationGate>{children}</AppHydrationGate>
      </body>
    </html>
  );
}
