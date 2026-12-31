import {workos} from './auth.ts';

// Removing a directory identity requires a deployment dedicated to Carry.
// A shared identity provider must keep this disabled.
export function managesIdentity(env=process.env){
  return !!env.WORKOS_API_KEY&&!!env.WORKOS_CLIENT_ID&&env.CARRY_REMOVAL_WORKOS_CLIENT_ID===env.WORKOS_CLIENT_ID;
}

export async function removeProviderUser(subject:string) {
  if(!managesIdentity()||!/^user_[A-Za-z0-9]+$/.test(subject))throw Error('Identity removal is not configured.');
  const directory=workos();
  async function present(){
    try {
      const user=await directory.getUser(subject);
      if(user.id!==subject)throw Error('Identity changed.');
      return true;
    } catch(error) {
      // Absence can only be confirmed by reading the exact user.
      if(!error||typeof error!=='object'||!('status' in error)||error.status!==404)throw error;
      return false;
    }
  }
  if(!await present())return;
  try {await directory.deleteUser(subject)}
  catch(error) {
    if(!error||typeof error!=='object'||!('status' in error)||error.status!==404||await present())throw error;
  }
}
