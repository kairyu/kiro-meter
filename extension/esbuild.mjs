import * as esbuild from "esbuild";

const watch = process.argv.includes("--watch");

const ctx = await esbuild.context({
  entryPoints: ["src/extension.ts"],
  bundle: true,
  outfile: "dist/extension.js",
  platform: "node",
  format: "cjs",
  target: "node20",
  external: ["vscode"],
  // Build stamp. A running window compares it with the bundle on disk to notice that a newer
  // build was installed and it needs "Developer: Reload Window".
  define: { __KIRO_METER_BUILD__: JSON.stringify(`kiro-meter-build:${Date.now().toString(36)}`) },
  sourcemap: true,
  logLevel: "info",
});

if (watch) {
  await ctx.watch();
} else {
  await ctx.rebuild();
  await ctx.dispose();
}
