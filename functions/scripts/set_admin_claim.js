/* eslint-disable no-console */
const admin = require("firebase-admin");

async function main() {
  const email = process.argv[2];
  if (!email) {
    console.error("Usage: node scripts/set_admin_claim.js <user-email>");
    process.exit(1);
  }

  if (admin.apps.length === 0) {
    admin.initializeApp();
  }

  const user = await admin.auth().getUserByEmail(email);
  await admin.auth().setCustomUserClaims(user.uid, {admin: true});

  console.log(`Admin claim set for ${email} (uid: ${user.uid})`);
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
