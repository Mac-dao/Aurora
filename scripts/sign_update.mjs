#!/usr/bin/env node
// Sign an Aurora update zip with the Ed25519 update key.
// Usage: node scripts/sign_update.mjs Aurora.zip /path/to/aurora-ed25519-private.pem > Aurora.zip.sig
import fs from 'node:fs';
import crypto from 'node:crypto';

const [zipPath, keyPath] = process.argv.slice(2);
if (!zipPath || !keyPath) {
  console.error('usage: node scripts/sign_update.mjs <Aurora.zip> <private-key.pem>');
  process.exit(1);
}
const privateKey = crypto.createPrivateKey(fs.readFileSync(keyPath));
const data = fs.readFileSync(zipPath);
const signature = crypto.sign(null, data, privateKey);
process.stdout.write(signature.toString('base64') + '\n');
