// Role-based access helpers for the PTM module. Kept separate from the main access.ts
// so the PTM feature is self-contained and does not touch unrelated files.

export const canManage_ptm = (role: string | undefined | null): boolean =>
  role === 'admin' || role === 'office_assistant';

export const canMark_ptm = (role: string | undefined | null): boolean =>
  role === 'admin' || role === 'teacher';
