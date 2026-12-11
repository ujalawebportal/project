import { supabase } from '@/lib/supabase';

// Both calls are server-side functions. The browser only sends the scanned code and the
// date; the database decides whether the person scanning is allowed to mark attendance,
// whether a teacher is reaching outside their own classes, and whether the code belongs
// to this school at all.

export type ScanAttendanceOk = {
  ok: true;
  studentId: string;
  studentName: string;
  className: string | null;
  sectionName: string | null;
  rollNumber: string | null;
  admissionNumber: string | null;
  status: string;
  markedNow: boolean;
  message: string;
};

export type ScanFailure = { ok: false; code: string; message: string };

export type ScanAttendanceResult = ScanAttendanceOk | ScanFailure;

const scanMessage = (code: string): string => {
  if (code === 'not_authorized') return 'Your account cannot mark attendance, or this student is not in your classes.';
  if (code === 'unknown_code') return 'That code was not issued by this school.';
  return 'The scan could not be recorded. Check your connection and try again.';
};

type RawScan = {
  ok?: unknown;
  error?: unknown;
  student_id?: unknown;
  student_name?: unknown;
  class_name?: unknown;
  section_name?: unknown;
  roll_number?: unknown;
  admission_number?: unknown;
  status?: unknown;
  marked_now?: unknown;
  message?: unknown;
};

export async function scanStudentAttendance(code: string, date: string): Promise<ScanAttendanceResult> {
  try {
    const { data, error } = await supabase.rpc('scan_student_attendance', { p_code: code, p_date: date });
    if (error) return { ok: false, code: 'network', message: scanMessage('network') };

    const raw = (data ?? {}) as RawScan;
    if (raw.error) {
      const code = String(raw.error);
      return { ok: false, code, message: scanMessage(code) };
    }
    if (raw.ok !== true) return { ok: false, code: 'network', message: scanMessage('network') };

    return {
      ok: true,
      studentId: String(raw.student_id ?? ''),
      studentName: typeof raw.student_name === 'string' ? raw.student_name : 'Student',
      className: typeof raw.class_name === 'string' ? raw.class_name : null,
      sectionName: typeof raw.section_name === 'string' ? raw.section_name : null,
      rollNumber: raw.roll_number == null ? null : String(raw.roll_number),
      admissionNumber: typeof raw.admission_number === 'string' ? raw.admission_number : null,
      status: typeof raw.status === 'string' ? raw.status : 'present',
      markedNow: raw.marked_now === true,
      message: typeof raw.message === 'string' ? raw.message : 'Marked present',
    };
  } catch {
    return { ok: false, code: 'network', message: scanMessage('network') };
  }
}

export type GatePassCheck = {
  ok: true;
  id: string;
  gatePassId: string;
  studentName: string | null;
  className: string | null;
  sectionName: string | null;
  rollNumber: string | null;
  leaveDate: string | null;
  exitTime: string | null;
  receiverName: string | null;
  receiverCnic: string | null;
  reason: string | null;
  approvalStatus: string;
  approvedBy: string | null;
  verified: boolean;
};

export type GatePassLookup = GatePassCheck | ScanFailure;

const passMessage = (code: string): string => {
  if (code === 'not_authorized') return 'Your account is not allowed to check gate passes.';
  if (code === 'unknown_code') return 'That code is not a gate pass issued by this school.';
  return 'The gate pass could not be checked. Check your connection and try again.';
};

export async function lookupGatePass(code: string): Promise<GatePassLookup> {
  try {
    const { data, error } = await supabase.rpc('lookup_gate_pass', { p_code: code });
    if (error) return { ok: false, code: 'network', message: passMessage('network') };

    const raw = (data ?? {}) as Record<string, unknown>;
    if (raw.error) {
      const code = String(raw.error);
      return { ok: false, code, message: passMessage(code) };
    }
    if (raw.ok !== true) return { ok: false, code: 'network', message: passMessage('network') };

    const text = (value: unknown): string | null => (typeof value === 'string' ? value : null);
    return {
      ok: true,
      id: String(raw.id ?? ''),
      gatePassId: text(raw.gate_pass_id) ?? '—',
      studentName: text(raw.student_name),
      className: text(raw.class_name),
      sectionName: text(raw.section_name),
      rollNumber: raw.roll_number == null ? null : String(raw.roll_number),
      leaveDate: text(raw.leave_date),
      exitTime: text(raw.exit_time),
      receiverName: text(raw.receiver_name),
      receiverCnic: text(raw.receiver_cnic),
      reason: text(raw.reason),
      approvalStatus: text(raw.approval_status) ?? 'approved',
      approvedBy: text(raw.approved_by),
      verified: raw.verified === true,
    };
  } catch {
    return { ok: false, code: 'network', message: passMessage('network') };
  }
}
