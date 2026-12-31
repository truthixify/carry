import { decisionRequest, type Decision, type DecisionRequest } from '../../lib/carry/decisions';
import type { Account } from '../../lib/carry/contract';

// Each withdrawal has its own key, so two tabs cannot discard each other's
// cancellation. The queue contains identifiers only, never proposed text.
const prefix=(a:Account)=>'carry:withdraw:v1:'+a.owner+':'+a.device+':';
export function queued(a:Account) {
  const results:DecisionRequest[]=[];
  try {
    for(const key of Object.keys(localStorage).filter(k=>k.startsWith(prefix(a)))) {
      const parsed=decisionRequest.safeParse(JSON.parse(localStorage.getItem(key)??'null'));
      if(!parsed.success) continue;
      const request=parsed.data,c=request.command;
      if(c.kind==='respond'&&c.choice==='withdraw'&&request.owner===a.owner&&key===prefix(a)+request.operation)
        results.push(request);
    }
  } catch { /* With storage disabled a withdrawal must be confirmed online. */ }
  return results;
}
export function withdrawal(a:Account,d:Decision):DecisionRequest {
  return {action:'decision',owner:a.owner,operation:crypto.randomUUID(),space:d.space,
    command:{kind:'respond',choice:'withdraw',decision:d.id,version:d.version}};
}
export function enqueue(a:Account,req:DecisionRequest) {
  try {
    localStorage.setItem(prefix(a)+req.operation,JSON.stringify(req));
    return true;
  } catch {return false;}
}
export function forgetWithdrawal(a:Account,req:DecisionRequest) {
  try {localStorage.removeItem(prefix(a)+req.operation);} catch { /* Operation replay is idempotent. */ }
}
