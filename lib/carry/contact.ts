import { z } from 'zod';
export const contact=z.strictObject({
  action:z.literal('support'),
  reference:z.uuidv4(),
  message:z.strictObject({
    topic:z.enum(['Access','Installation','Accessibility','Account removal','Problem with Carry']),
    body:z.string().trim().min(8).max(2000),
  }).optional(),
});
export type ContactStatus={at:number;until:number;response?:string};
