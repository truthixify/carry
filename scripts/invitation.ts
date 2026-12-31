import { Database } from '../lib/carry/database.ts';
import { createInvitation } from '../lib/carry/identity.ts';
import { provider } from '../lib/carry/auth.ts';

const origin = URL.parse(process.env.CARRY_ORIGIN || '');
if (!origin || !process.env.CARRY_ACCOUNTS_DB || process.env.CARRY_ACCOUNTS_DB === ':memory:' ||
    provider(origin.host)!=='invite' || !process.argv.includes('--issue') || process.stdout.isTTY) {
  throw new Error('Use the invite-only integration service with --issue and redirect output to a private file.');
}
const db=new Database();
try {
  const invite=createInvitation(db,Date.parse(process.env.CARRY_INVITE_UNTIL!));
  process.stdout.write('Carry · Private test invitation\n\n'+origin.origin+'/signup\n\n'+
    'Single-use invitation code\n'+invite.value+'\n\n'+
    'Use the code once to create your account. Keep your recovery code private. '+
    'On your other devices, sign in with the same username and passphrase. '+
    'Use fictional notes for testing.\n\nExpires '+new Date(invite.expires).toUTCString()+'\n');
} finally { db.close(); }
