import type { UserRole } from '@/lib/auth';

// The accounts office and the office counter work in the same screens as the administrator
// but may not take certain decisions alone. These predicates are the single place that rule
// is written, so a screen asks a question rather than re-inventing which role is which.

export const isAccountantRole = (role: UserRole | undefined | null): boolean => role === 'accountant';

export const isOfficeAssistantRole = (role: UserRole | undefined | null): boolean => role === 'office_assistant';

// The two counter roles. A record they save is locked: they may look it up and print it, but
// the wording and the figures stay with the school office. They also take no part in payroll,
// fee adjustments or the fee approval queue.
export const isCounterRole = (role: UserRole | undefined | null): boolean =>
  role === 'accountant' || role === 'office_assistant';

// Releasing a half-day gate pass is the principal's or the office assistant's call.
export const canApproveGatePassRole = (role: UserRole | undefined | null): boolean =>
  role === 'admin' || role === 'office_assistant';

// Issuing a certificate and releasing it to the family portals stays with the administrator.
export const canIssueCertificatesRole = (role: UserRole | undefined | null): boolean => role === 'admin';

// Marking the daily register is the class teacher's job, and the accounts office keeps it up
// to date as students arrive. The office counter reads it but does not mark it.
export const canMarkAttendanceRole = (role: UserRole | undefined | null): boolean =>
  role === 'admin' || role === 'teacher' || role === 'accountant';

// Scanning a staff QR/barcode to record check-in and check-out is done by the administrator,
// the office assistant and the accountant. Teachers and family portal roles cannot scan.
export const canScanStaffAttendanceRole = (role: UserRole | undefined | null): boolean =>
  role === 'admin' || role === 'office_assistant' || role === 'accountant';
