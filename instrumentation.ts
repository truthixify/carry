// The packaged account service can restart while both Apple clients are closed.
// Only the integration Sprite with an existing account store may resume a request.
export async function register() {
  if(process.env.NEXT_RUNTIME==='nodejs') {
    const path=process.env.CARRY_ACCOUNTS_DB;
    if(process.env.NEXT_PHASE==='phase-production-build'||process.env.CARRY_PREVIEW==='1'||
       process.env.CARRY_APP_ENV!=='integration'||process.env.CARRY_IDENTITY!=='workos'||
       !process.env.CARRY_WORKSPACE_PREPARATION||!path?.startsWith('/'))return;
    const {configuredWorkspaceGrant}=await import('./lib/carry/workspace-sprite.ts');
    if(!configuredWorkspaceGrant())return;
    const {lstatSync}=await import('node:fs');
    if(!lstatSync(/* turbopackIgnore: true */path,{throwIfNoEntry:false})?.isFile())return;
    const {accounts}=await import('./lib/carry/database.ts');
    const {restoreWorkspaceSessions}=await import('./lib/carry/preparation-run.ts');
    restoreWorkspaceSessions(accounts());
  }
}
