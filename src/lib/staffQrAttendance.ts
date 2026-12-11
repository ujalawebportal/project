import { supabase } from '@/lib/supabase';

export type StaffScanAction = 'check_in' | 'check_out' | 'already_done';

export type StaffScanResult = {
  ok: boolean;
  action: StaffScanAction | null;
  staffUserId: string | null;
  staffName: string | null;
  staffRole: string | null;
  status: string | null;
  checkInAt: string | null;
  checkOutAt: string | null;
  message: string;
};

const asResult = (value: unknown): StaffScanResult => {
  const raw = (value ?? {}) as Record<string, unknown>;
  const error = typeof raw.error === 'string' ? raw.error : null;
  if (error) {
    return {
      ok: false,
      action: null,
      staffUserId: null,
      staffName: null,
      staffRole: null,
      status: null,
      checkInAt: null,
      checkOutAt: null,
      message:
        error === 'not_authorized'
          ? 'You are not authorized to scan staff attendance.'
          : error === 'unknown_code'
            ? 'This code does not match any staff member.'
            : 'The scan could not be processed.',
    };
  }
  const action = raw.action as StaffScanAction | null;
  return {
    ok: raw.ok === true,
    action,
    staffUserId: typeof raw.staff_user_id === 'string' ? raw.staff_user_id : null,
    staffName: typeof raw.staff_name === 'string' ? raw.staff_name : null,
    staffRole: typeof raw.staff_role === 'string' ? raw.staff_role : null,
    status: typeof raw.status === 'string' ? raw.status : null,
    checkInAt: typeof raw.check_in_at === 'string' ? raw.check_in_at : null,
    checkOutAt: typeof raw.check_out_at === 'string' ? raw.check_out_at : null,
    message: typeof raw.message === 'string' ? raw.message : 'The scan was processed.',
  };
};

export async function scanStaffCheckIn(code: string): Promise<StaffScanResult> {
  try {
    const { data, error } = await supabase.rpc('scan_staff_check_in', { p_code: code });
    if (error) {
      return {
        ok: false,
        action: null,
        staffUserId: null,
        staffName: null,
        staffRole: null,
        status: null,
        checkInAt: null,
        checkOutAt: null,
        message: 'Could not reach the school server. Check your connection and try again.',
      };
    }
    return asResult(data);
  } catch {
    return {
      ok: false,
      action: null,
      staffUserId: null,
      staffName: null,
      staffRole: null,
      status: null,
      checkInAt: null,
      checkOutAt: null,
      message: 'Could not reach the school server. Check your connection and try again.',
    };
  }
}

// Today's staff attendance summary for the admin dashboard card.
export type StaffAttendanceSummary = {
  total: number;
  present: number;
  late: number;
  absent: number;
  leave: number;
  unmarked: number;
  checkedIn: number;
  checkedOut: number;
};

export async function fetchStaffAttendanceSummary(date: string): Promise<StaffAttendanceSummary> {
  try {
    const { data, error } = await supabase
      .from('school_staff_attendance')
      .select('status, check_in_at, check_out_at')
      .eq('attendance_date', date);
    if (error) return { total: 0, present: 0, late: 0, absent: 0, leave: 0, unmarked: 0, checkedIn: 0, checkedOut: 0 };
    const rows = (data ?? []) as { status: string; check_in_at: string | null; check_out_at: string | null }[];
    return {
      total: 0,
      present: rows.filter((r) => r.status === 'present').length,
      late: rows.filter((r) => r.status === 'late').length,
      absent: rows.filter((r) => r.status === 'absent').length,
      leave: rows.filter((r) => r.status === 'leave').length,
      unmarked: 0,
      checkedIn: rows.filter((r) => r.check_in_at !== null).length,
      checkedOut: rows.filter((r) => r.check_out_at !== null).length,
    };
  } catch {
    return { total: 0, present: 0, late: 0, absent: 0, leave: 0, unmarked: 0, checkedIn: 0, checkedOut: 0 };
  }
}
