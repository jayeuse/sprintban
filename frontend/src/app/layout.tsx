import type { Metadata } from "next";
import { Atkinson_Hyperlegible, Shantell_Sans } from "next/font/google";
import type { ReactNode } from "react";

import { Providers } from "./providers";
import "./globals.css";

const marker = Shantell_Sans({ subsets: ["latin"], variable: "--font-shantell" });
const text = Atkinson_Hyperlegible({
  subsets: ["latin"],
  weight: ["400", "700"],
  variable: "--font-atkinson",
});

export const metadata: Metadata = { title: "Sprintban" };

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en" className={`${marker.variable} ${text.variable}`}>
      <body className="min-h-dvh">
        <Providers>{children}</Providers>
      </body>
    </html>
  );
}
