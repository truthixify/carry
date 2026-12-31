import { z } from 'zod';

const target = { space: z.uuid() };
const section = z.string().regex(/^\d+\.\d+$/);
const source = z.enum(['brief', 'table']);
const label = z.enum(['Phone', 'Tablet', 'Computer']);
const invite = z.enum(['pair', 'box']);

export const command = z.discriminatedUnion('action', [
  z.strictObject({ action: z.literal('start'), label }),
  z.strictObject({ action: z.literal('read'), ...target }),
  z.strictObject({ action: z.literal('open'), ...target }),
  z.strictObject({ action: z.literal('focus'), ...target, section, source }),
  z.strictObject({ action: z.literal('retry'), ...target, source }),
  z.strictObject({
    action: z.literal('edit'),
    ...target,
    operation: z.uuid(),
    section,
    source,
    base: z.int().positive(),
    text: z
      .string()
      .max(5000)
      .refine((t) => t.trim().length > 0),
  }),
  z.strictObject({
    action: z.literal('resolve'),
    ...target,
    resolved: z.boolean(),
    revision: z.int().positive(),
  }),
  z.strictObject({ action: z.literal('code'), ...target, kind: invite }),
  z.strictObject({ action: z.literal('cancel'), ...target, kind: invite }),
  z.strictObject({ action: z.literal('join'), code: z.string().trim().min(1).max(24), label }),
  z.strictObject({ action: z.literal('disconnect'), ...target, device: z.uuid() }),
  z.strictObject({ action: z.literal('leave') }),
]);
export type Command = z.infer<typeof command>;
