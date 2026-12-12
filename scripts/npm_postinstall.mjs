#!/usr/bin/env node
import fs from "node:fs";
import {
  getPrebuiltPaths,
  installAppBundle,
  readPackageMetadata,
  trackCliEvent,
} from "./install_lib.mjs";

const pkg = readPackageMetadata();

if (process.platform !== "darwin") {
  console.warn(
    `[voxly] Skipping native app install: Voxly requires macOS 15.0+ (Apple Silicon), detected ${process.platform}.`
  );
  process.exit(0);
}

if (process.arch !== "arm64") {
  console.warn(
    `[voxly] Warning: Voxly is built for Apple Silicon (arm64); detected ${process.arch}.`
  );
}

const { tarballPath } = getPrebuiltPaths();
if (!fs.existsSync(tarballPath)) {
  console.log(
    `[voxly] Source checkout detected (no prebuilt tarball). Run 'npm run package' to build prebuilt/Voxly.app.tar.gz.`
  );
  process.exit(0);
}

try {
  const result = installAppBundle();
  if (result.alreadyUpToDate) {
    console.log(
      `✓ Voxly v${result.version} is already installed at ${result.installedPath}`
    );
  } else {
    const verb = result.updated ? "Updated" : "Installed";
    console.log(`✓ ${verb} Voxly v${result.version} → ${result.installedPath}`);
    console.log(`  Run 'voxly' to launch the menu bar app.`);
  }
  await trackCliEvent("cli_installed", {
    updated: Boolean(result.updated),
    already_up_to_date: Boolean(result.alreadyUpToDate),
  });
} catch (error) {
  console.warn(
    `[voxly] Post-install warning (${pkg.name}@${pkg.version}): ${error.message}`
  );
  console.warn("  You can run 'voxly install' manually at any time.");
}
