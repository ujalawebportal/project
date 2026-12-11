import { supabase } from '@/lib/supabase';
import type { Student } from '@/lib/schoolTypes';

// ============================================================================
// Types — the rows the student and attendance reports are worked out from
// ============================================================================

// One marked day for one student. The reports are worked out in the browser from this
// flat list, so a summary, a month-by-month breakdown and a chronic-absence audit are all
// reading the same marks rather than each asking the database its own question.
export type AttendanceMark = {
  student_id: string;
  attendance_date: string;
  status: string;
};

export type GatePassEntry = {
  id: string;
  gate_pass_id: string;
  student_id: string;
  leave_date: string;
  exit_time: string | null;
  request_mode: string;
  receiver_name: string;
  receiver_cnic: string;
  reason: string;
  approved_by: string;
  created_at: string;
};

export type SectionRecord = {
  class_name: string;
  section_name: string;
  class_teacher: string | null;
  capacity: number | null;
};

// A certificate that has been issued to a leaving student. The SLC register reads the
// leaving certificate rows from here, because that is where the approval state lives.
export type LeavingCertificateRecord = {
  id: string;
  student_id: string;
  certificate_type: string;
  certificate_number: string | null;
  slc_serial_number: string | null;
  issued_on: string;
  approval_status: string;
  approved_by: string | null;
  approved_at: string | null;
};

export type StudentReportBundle = {
  students: Student[];
  attendance: AttendanceMark[];
  gatePasses: GatePassEntry[];
  sections: SectionRecord[];
  certificates: LeavingCertificateRecord[];
  // True when the attendance read hit its cap, so the sheets can say so plainly rather
  // than quietly reporting a shorter history than the school actually has.
  attendanceCapped: boolean;
  error: string | null;
};

// What the filter bar narrows every report to. A blank field means "no narrowing", so an
// office user can open a report with nothing set and see the whole school.
export type StudentReportFilters = {
  className: string;
  sectionName: string;
  dateFrom: string;
  dateTo: string;
  admFrom: string;
  admTo: string;
  month: string;
  year: string;
};

export const EMPTY_STUDENT_REPORT_FILTERS: StudentReportFilters = {
  className: '', sectionName: '', dateFrom: '', dateTo: '', admFrom: '', admTo: '', month: '', year: '',
};

// ============================================================================
// Reads
// ============================================================================

const STUDENT_COLUMNS = [
  'id', 'admission_number', 'admission_date', 'date_of_birth', 'full_name', 'gender',
  'class_name', 'section_name', 'admitted_in_class', 'guardian_name', 'guardian_phone',
  'fathers_name', 'fathers_cnic', 'student_form_b', 'last_school', 'last_class',
  'tc_slc_number', 'photo_url', 'roll_number', 'mother_number', 'area', 'current_address',
  'permanent_address', 'father_contact_number', 'messaging_number', 'whatsapp_number',
  'father_profession', 'guardian_relationship', 'status', 'data_source',
  'leaving_date', 'leaving_reason', 'leaving_remarks', 'leaving_status', 'leaving_class',
  'progress', 'conduct', 'fee_paid_upto', 'leaving_certificate_number',
  'leaving_certificate_date', 'attendance_summary', 'slc_serial_number',
  'submitted_b_form', 'submitted_father_cnic', 'submitted_previous_tc',
  'submitted_birth_certificate', 'submitted_photos', 'submitted_other_docs',
  'submitted_b_form_file', 'submitted_father_cnic_file', 'submitted_previous_tc_file',
  'submitted_birth_certificate_file', 'submitted_photos_file', 'submitted_other_docs_file',
].join(', ');

// Everything the seventeen reports need, in one round trip. Attendance is capped at the
// most recent marks so a school with years of history still loads quickly; the sheet says
// so plainly when the cap is reached.
const ATTENDANCE_LIMIT = 40000;

export async function fetchStudentReportBundle(): Promise<StudentReportBundle> {
  const empty: StudentReportBundle = {
    students: [], attendance: [], gatePasses: [], sections: [], certificates: [], attendanceCapped: false, error: null,
  };

  try {
    const [studentsR, attendanceR, passesR, sectionsR, certificatesR] = await Promise.all([
      supabase.from('school_students').select(STUDENT_COLUMNS).order('admission_date', { ascending: false }),
      supabase.from('school_attendance').select('student_id, attendance_date, status').order('attendance_date', { ascending: false }).limit(ATTENDANCE_LIMIT),
      supabase.from('school_half_day_leaves').select('id, gate_pass_id, student_id, leave_date, exit_time, request_mode, receiver_name, receiver_cnic, reason, approved_by, created_at').order('leave_date', { ascending: false }).limit(4000),
      supabase.from('school_sections').select('class_name, section_name, class_teacher, capacity'),
      supabase.from('school_student_certificates').select('id, student_id, certificate_type, certificate_number, slc_serial_number, issued_on, approval_status, approved_by, approved_at'),
    ]);

    const failure = studentsR.error ?? attendanceR.error ?? passesR.error ?? sectionsR.error ?? certificatesR.error;
    if (failure) return { ...empty, error: failure.message };

    const attendance = (attendanceR.data ?? []) as AttendanceMark[];

    return {
      students: (studentsR.data ?? []) as unknown as Student[],
      attendance,
      gatePasses: (passesR.data ?? []) as GatePassEntry[],
      sections: ((sectionsR.data ?? []) as SectionRecord[]).map((row) => ({ ...row, section_name: row.section_name ?? '' })),
      certificates: (certificatesR.data ?? []) as LeavingCertificateRecord[],
      attendanceCapped: attendance.length >= ATTENDANCE_LIMIT,
      error: null,
    };
  } catch (err) {
    console.error('The student report data could not be loaded.', err);
    return { ...empty, error: 'The student report data could not be loaded.' };
  }
}

export const ATTENDANCE_READ_LIMIT = ATTENDANCE_LIMIT;
