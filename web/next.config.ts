import type { NextConfig } from "next";

// Archivos estaticos: la web no tiene servidor propio ni claves secretas.
const config: NextConfig = { output: "export", trailingSlash: true };

export default config;
