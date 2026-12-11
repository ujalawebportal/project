import {
  AlertTriangle, BarChart3, Cake, CalendarDays, CalendarRange, ClipboardList, Contact, DoorOpen,
  FileCheck2, FileWarning, Home, ScrollText, UserMinus, UserPlus, Users,
} from 'lucide-react';
import { findSiblingGroups } from '@/lib/feeAdjustments';
import { documentReceived } from '@/lib/documentGaps';
import { MONTH_NAMES, toDateKey } from '@/lib/attendance';
import { compareRoster, rollLabel } from '@/lib/studentRoll';
import type { Student } from '@/lib/schoolTypes';
import {
  ATTENDANCE_READ_LIMIT,
  type StudentReportBundle,
  type StudentReportFilters,
} from '@/lib/studentReportData';
import type { ReportModel, ReportSection } from '@/lib/reportModel';
import { reportCsv, reportFileName } from '@/lib/reportModel';

// ============================================================================
// Catalog
// ============================================================================

export type StudentReportId =
  | 'admission-withdraw-register'
  | 'new-admissions'
  | 'withdrawn-register'
  | 'total-strength'
  | 'phone-book'
  | 'family-siblings'
  | 'area-birthdays'
  | 'psra-age-enrolment'
  | 'submitted-documents'
  | 'missing-documents'
  | 'slc-issued'
  | 'slc-not-issued'
  | 'attendance-sheet-blank'
  | 'attendance-summary'
  | 'attendance-monthwise'
  | 'chronic-absentees'
  | 'gate-pass-register'
  | 'age-eligibility';

export type StudentReportGroupId = 'admissions' | 'documents' | 'attendance';

export type StudentReportCard = {
  id: StudentReportId;
  title: string;
  hint: string;
  group: StudentReportGroupId;
  icon: typeof Users;
  paper: 'A4' | 'A4 landscape';
};

export const STUDENT_REPORT_GROUPS: { id: StudentReportGroupId; label: string; hint: string }[] = [
  { id: 'admissions', label: 'Admission, family & directory reports', hint: 'Who joined, who left, how many are on the roll, and how to reach every family.' },
  { id: 'documents', label: 'Documents & leaving certificate (SLC) audits', hint: 'What paperwork is complete, what is still missing, and which leaving certificates are outstanding.' },
  { id: 'attendance', label: 'Attendance, gate pass & diagnostic alerts', hint: 'Blank registers for the teacher, attendance summaries, and the children who need chasing.' },
];

export const STUDENT_REPORT_CARDS: StudentReportCard[] = [
  {
    id: 'admission-withdraw-register', group: 'admissions', icon: ClipboardList, paper: 'A4',
    title: 'Admission & Withdraw Register',
    hint: 'The master register of every student on record with their admission and leaving dates. Narrow it by a date range or an admission number range.',
  },
  {
    id: 'new-admissions', group: 'admissions', icon: UserPlus, paper: 'A4',
    title: 'New Admissions Register',
    hint: 'A date-wise log of the children newly enrolled, with a month-by-month count at the top.',
  },
  {
    id: 'withdrawn-register', group: 'admissions', icon: UserMinus, paper: 'A4',
    title: 'Withdrawn / Pass-Out Register',
    hint: 'A date-wise log of the students who left the school or graduated, with the reason recorded.',
  },
  {
    id: 'total-strength', group: 'admissions', icon: Users, paper: 'A4',
    title: 'Students Total Strength',
    hint: 'Class and section-wise boys, girls and total active students, with class totals underneath.',
  },
  {
    id: 'phone-book', group: 'admissions', icon: Contact, paper: 'A4',
    title: "Student's Phone Book",
    hint: 'A class-wise directory with the student name, father name, WhatsApp / phone number and home address.',
  },
  {
    id: 'family-siblings', group: 'admissions', icon: Home, paper: 'A4',
    title: 'Family & Siblings Master Directory',
    hint: 'All enrolled brother-and-sister families together, showing each child\u2019s class, section and combined status.',
  },
  {
    id: 'area-birthdays', group: 'admissions', icon: Cake, paper: 'A4',
    title: 'Area / Locality & Monthly Birthdays List',
    hint: 'Students grouped by residential area for transport planning, followed by the birthdays falling in the chosen month.',
  },
  {
    id: 'psra-age-enrolment', group: 'admissions', icon: BarChart3, paper: 'A4 landscape',
    title: 'PSRA Age-Wise Enrolment Report',
    hint: 'Active students grouped by class and their exact age on the cut-off date, with boys, girls and combined totals for every age.',
  },
  {
    id: 'submitted-documents', group: 'documents', icon: FileCheck2, paper: 'A4',
    title: 'Submitted Documents List',
    hint: 'Students whose paperwork is complete \u2014 photo, B-Form, father CNIC and the previous school certificate.',
  },
  {
    id: 'missing-documents', group: 'documents', icon: FileWarning, paper: 'A4',
    title: 'Missing Documents Audit',
    hint: 'Exactly which students are still missing a photo, B-Form, father CNIC or previous SLC, so the office can chase them.',
  },
  {
    id: 'slc-issued', group: 'documents', icon: ScrollText, paper: 'A4',
    title: 'Leaving Certificate (SLC) Issued Register',
    hint: 'Withdrawn and pass-out students whose SLC has been issued, with the serial number, issue date and approval state.',
  },
  {
    id: 'slc-not-issued', group: 'documents', icon: FileWarning, paper: 'A4',
    title: 'Leaving Certificate (SLC) Not Issued List',
    hint: 'Students who have left but are still waiting for their leaving certificate.',
  },
  {
    id: 'attendance-sheet-blank', group: 'attendance', icon: CalendarDays, paper: 'A4 landscape',
    title: 'Monthly Attendance Sheet (Blank)',
    hint: 'An empty day 1 to 31 register for a class and section, ready to be marked by hand and filed.',
  },
  {
    id: 'attendance-summary', group: 'attendance', icon: CalendarRange, paper: 'A4',
    title: 'Students Attendance Summary',
    hint: 'Present, absent, leave, half-day and late days with the attendance percentage for every student.',
  },
  {
    id: 'attendance-monthwise', group: 'attendance', icon: CalendarDays, paper: 'A4 landscape',
    title: 'Students Attendance Summary (Month-Wise)',
    hint: 'A month-by-month breakdown of each student\u2019s attendance across the session.',
  },
  {
    id: 'chronic-absentees', group: 'attendance', icon: AlertTriangle, paper: 'A4',
    title: 'Chronic Absentees & Low-Attendance Alert (below 75%)',
    hint: 'Students under 75% attendance or with three or more school days missed in a row.',
  },
  {
    id: 'gate-pass-register', group: 'attendance', icon: DoorOpen, paper: 'A4',
    title: 'Half-Day Gate Pass & Early Leave Register',
    hint: 'The security log of early departures: exit time, reason and who collected the child.',
  },
  {
    id: 'age-eligibility', group: 'attendance', icon: ClipboardList, paper: 'A4',
    title: 'Student Age & Board Eligibility Audit',
    hint: 'The exact age in years and months worked out from the date of birth, for board registration checks.',
  },
];

// ============================================================================
// Shared helpers
// ============================================================================

const dash = (value: string | null | undefined) => (value && String(value).trim() ? String(value) : '—');
const blank = (value: string | null | undefined) => !(value ?? '').trim();
const day = (value: string | null | undefined) => (value ?? '').slice(0, 10);

// The low-attendance line. It is the same 75% the attendance policy screens talk about,
// so a child flagged here is flagged on the register as well.
const LOW_ATTENDANCE = 75;
const CONSECUTIVE_LIMIT = 3;

const isActive = (student: Student) => student.status === 'active';
const hasLeft = (student: Student) => student.status === 'withdrawn' || student.status === 'promoted';

const statusLabel = (student: Student) =>
  student.status === 'promoted' ? 'Pass Out' : student.status === 'withdrawn' ? 'Inactive' : student.status === 'pending' ? 'Pending' : 'Active';

const genderOf = (student: Student): 'Boy' | 'Girl' | 'Not stated' => {
  const value = (student.gender ?? '').trim().toLowerCase();
  if (value.startsWith('g')) return 'Girl';
  if (value.startsWith('b')) return 'Boy';
  return 'Not stated';
};

const sectionKey = (className: string, sectionName: string) => `${className} · ${sectionName || '—'}`;

const compareClassSection = (a: { className: string; sectionName: string }, b: { className: string; sectionName: string }) =>
  a.className.localeCompare(b.className, undefined, { numeric: true }) || a.sectionName.localeCompare(b.sectionName, undefined, { numeric: true });

const contactFor = (student: Student) =>
  [student.whatsapp_number, student.messaging_number, student.guardian_phone, student.father_contact_number, student.mother_number]
    .map((value) => (value ?? '').trim())
    .find((value) => value !== '') ?? '';

const addressFor = (student: Student) =>
  [student.current_address, student.permanent_address].map((value) => (value ?? '').trim()).find((value) => value !== '') ?? '';

const admissionNumeric = (value: string | null | undefined) => {
  const digits = (value ?? '').replace(/\D/g, '');
  if (!digits) return null;
  const parsed = Number(digits);
  return Number.isFinite(parsed) ? parsed : null;
};

const inAdmissionRange = (value: string | null | undefined, filters: StudentReportFilters) => {
  if (!filters.admFrom && !filters.admTo) return true;
  const number = admissionNumeric(value);
  const from = filters.admFrom ? admissionNumeric(filters.admFrom) : null;
  const to = filters.admTo ? admissionNumeric(filters.admTo) : null;
  if (number === null) return false;
  if (from !== null && number < from) return false;
  if (to !== null && number > to) return false;
  return true;
};

// Class, section and admission-number narrowing. This is the part of the filter bar that
// applies to the student reports, as opposed to the attendance ones.
const inStudentScope = (student: Student, filters: StudentReportFilters) => {
  if (filters.className && student.class_name !== filters.className) return false;
  if (filters.sectionName && (student.section_name ?? '') !== filters.sectionName) return false;
  return inAdmissionRange(student.admission_number, filters);
};

const inDateWindow = (value: string | null | undefined, filters: StudentReportFilters) => {
  const key = day(value);
  if (!key) return false;
  if (filters.dateFrom && key < filters.dateFrom) return false;
  if (filters.dateTo && key > filters.dateTo) return false;
  return true;
};

// The attendance reports are narrowed by a month and year as well as a date window, because
// a register is usually asked for one month at a time.
const inAttendanceScope = (value: string | null | undefined, filters: StudentReportFilters) => {
  const key = day(value);
  if (!key) return false;
  if (filters.year && key.slice(0, 4) !== filters.year) return false;
  if (filters.month && key.slice(5, 7) !== filters.month.padStart(2, '0')) return false;
  return inDateWindow(key, filters);
};

const currentMonthNumber = () => String(new Date().getMonth() + 1);

const monthLabel = (key: string) => {
  const [year, month] = key.split('-');
  const index = Number(month) - 1;
  return `${MONTH_NAMES[index] ?? month} ${year}`;
};

const ageParts = (dateOfBirth: string | null | undefined, on: Date) => {
  const key = day(dateOfBirth);
  if (!key) return null;
  const born = new Date(`${key}T00:00:00`);
  if (Number.isNaN(born.getTime())) return null;
  let years = on.getFullYear() - born.getFullYear();
  let months = on.getMonth() - born.getMonth();
  if (on.getDate() < born.getDate()) months -= 1;
  if (months < 0) { years -= 1; months += 12; }
  if (years < 0) return null;
  return { years, months };
};

const ageLabel = (parts: { years: number; months: number } | null) =>
  parts ? `${parts.years} yr${parts.years === 1 ? '' : 's'} ${parts.months} mo` : '—';

// The filter line printed across the top of every sheet, so a printed page says what it
// was narrowed to without anyone having to remember.
const filterLine = (filters: StudentReportFilters, extra: string[] = []) => {
  const parts = [
    filters.className ? `Class: ${filters.className}` : 'Class: All classes',
    filters.sectionName ? `Section: ${filters.sectionName}` : 'Section: All sections',
    filters.dateFrom ? `From: ${filters.dateFrom}` : null,
    filters.dateTo ? `To: ${filters.dateTo}` : null,
    filters.admFrom || filters.admTo ? `Adm no.: ${filters.admFrom || 'start'} to ${filters.admTo || 'end'}` : null,
    filters.month || filters.year ? `Period: ${filters.month ? MONTH_NAMES[Number(filters.month) - 1] ?? filters.month : 'All months'} ${filters.year || ''}`.trim() : null,
    ...extra,
  ];
  return parts.filter((part): part is string => Boolean(part));
};

const activeRoster = (bundle: StudentReportBundle, filters: StudentReportFilters) =>
  bundle.students.filter((student) => isActive(student) && inStudentScope(student, filters)).sort(compareRoster);

const rosterByClass = (roster: Student[]): { className: string; sectionName: string; students: Student[] }[] => {
  const groups = new Map<string, Student[]>();
  for (const student of roster) {
    const key = `${student.class_name}\u0000${student.section_name ?? ''}`;
    groups.set(key, [...(groups.get(key) ?? []), student]);
  }
  return Array.from(groups.entries())
    .map(([key, students]) => {
      const [className, sectionName] = key.split('\u0000');
      return { className, sectionName, students: students.sort(compareRoster) };
    })
    .sort(compareClassSection);
};

const countBy = <T,>(rows: T[], key: (row: T) => string) => {
  const map = new Map<string, number>();
  for (const row of rows) map.set(key(row), (map.get(key(row)) ?? 0) + 1);
  return map;
};

// ============================================================================
// Attendance working — one pass over the marks per report
// ============================================================================

type MarkTally = { present: number; absent: number; leave: number; late: number; halfDay: number; marked: number };

const EMPTY_TALLY: MarkTally = { present: 0, absent: 0, leave: 0, late: 0, halfDay: 0, marked: 0 };

const tallyMarks = (marks: { status: string }[]): MarkTally => {
  const tally: MarkTally = { ...EMPTY_TALLY };
  for (const mark of marks) {
    tally.marked += 1;
    if (mark.status === 'present') tally.present += 1;
    else if (mark.status === 'absent') tally.absent += 1;
    else if (mark.status === 'leave') tally.leave += 1;
    else if (mark.status === 'late') tally.late += 1;
    else if (mark.status === 'half_day') tally.halfDay += 1;
  }
  return tally;
};

// Leave days are excluded from the denominator, because a child on approved leave was not
// expected in school and should not be marked down for it.
const percentageOf = (tally: MarkTally) => {
  const countable = tally.marked - tally.leave;
  if (countable <= 0) return 0;
  return Math.round(((tally.present + tally.late + tally.halfDay * 0.5) / countable) * 1000) / 10;
};

// The longest unbroken run of absent days, in date order. A day the child was marked
// present, on leave or late breaks the run.
const longestAbsenceRun = (marks: { attendance_date: string; status: string }[]) => {
  const ordered = [...marks].sort((a, b) => day(a.attendance_date).localeCompare(day(b.attendance_date)));
  let longest = 0;
  let run = 0;
  for (const mark of ordered) {
    if (mark.status === 'absent') { run += 1; longest = Math.max(longest, run); }
    else run = 0;
  }
  return longest;
};

const marksFor = (bundle: StudentReportBundle, filters: StudentReportFilters, studentIds: Set<string>) =>
  bundle.attendance.filter((mark) => studentIds.has(mark.student_id) && inAttendanceScope(mark.attendance_date, filters));

// Shown on an attendance sheet only when the history read actually hit its cap, so the
// office knows the older months are not in the figures rather than trusting them blindly.
const capNote = (bundle: StudentReportBundle) =>
  bundle.attendanceCapped
    ? `The attendance history is capped at the ${ATTENDANCE_READ_LIMIT.toLocaleString()} most recent marks, so an older month may be incomplete. Narrow the month and year filters to report on a specific period.`
    : '';

// ============================================================================
// Category 1 — Admission, family & directory
// ============================================================================

function admissionWithdrawRegister(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const rows = bundle.students
    .filter((student) => inStudentScope(student, filters))
    .filter((student) => {
      // A date window looks at the admission date and, for a child who has left, the
      // leaving date too, so one window can cover both halves of the register.
      if (!filters.dateFrom && !filters.dateTo) return true;
      return inDateWindow(student.admission_date, filters) || inDateWindow(student.leaving_date, filters);
    })
    .sort((a, b) => day(b.admission_date).localeCompare(day(a.admission_date)));

  const counts = countBy(rows, (student) => statusLabel(student));

  return {
    title: 'Admission & Withdraw Register',
    subtitle: filters.className ? `Register for ${filters.className}` : 'The master admission and withdrawal register',
    filters: filterLine(filters),
    kpis: [
      { label: 'Students listed', value: String(rows.length) },
      { label: 'Active', value: String(counts.get('Active') ?? 0) },
      { label: 'Inactive', value: String(counts.get('Inactive') ?? 0) },
      { label: 'Pass out', value: String(counts.get('Pass Out') ?? 0) },
    ],
    sections: [{
      head: ['#', 'Adm no.', 'Admitted', 'Student', 'Father / guardian', 'Class · Section', 'Status', 'Left on', 'Reason / remarks'],
      rows: rows.map((student, index) => [
        index + 1,
        student.admission_number,
        day(student.admission_date) || '—',
        student.full_name,
        dash(student.fathers_name || student.guardian_name),
        sectionKey(student.class_name, student.section_name),
        statusLabel(student),
        hasLeft(student) ? (day(student.leaving_date) || '—') : '—',
        dash(student.leaving_reason || student.leaving_remarks),
      ]),
    }],
    notes: [
      rows.length === 0 ? 'No student matches this date range or admission number range.' : '',
      'A date range narrows on the admission date, and on the leaving date for a student who has left, so one window can cover both halves of the register.',
    ].filter(Boolean),
  };
}

function newAdmissions(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const rows = bundle.students
    .filter((student) => inStudentScope(student, filters))
    .filter((student) => (!filters.dateFrom && !filters.dateTo ? true : inDateWindow(student.admission_date, filters)))
    .sort((a, b) => day(b.admission_date).localeCompare(day(a.admission_date)));

  const byMonth = countBy(rows.filter((student) => day(student.admission_date)), (student) => day(student.admission_date).slice(0, 7));

  return {
    title: 'New Admissions Register',
    subtitle: filters.className ? `New admissions in ${filters.className}` : 'Every child newly enrolled in the chosen dates',
    filters: filterLine(filters),
    kpis: [
      { label: 'Admissions listed', value: String(rows.length) },
      { label: 'Boys', value: String(rows.filter((student) => genderOf(student) === 'Boy').length) },
      { label: 'Girls', value: String(rows.filter((student) => genderOf(student) === 'Girl').length) },
      { label: 'Months covered', value: String(byMonth.size) },
    ],
    sections: [
      {
        title: 'Month-by-month count',
        head: ['Month', 'Admissions'],
        rows: Array.from(byMonth.entries()).sort((a, b) => b[0].localeCompare(a[0])).map(([key, count]) => [monthLabel(key), count]),
        foot: ['Total', rows.length],
      },
      {
        title: 'Admission log',
        head: ['#', 'Admitted on', 'Adm no.', 'Student', 'Father / guardian', 'Class · Section', 'Gender', 'Contact'],
        rows: rows.map((student, index) => [
          index + 1,
          day(student.admission_date) || '—',
          student.admission_number,
          student.full_name,
          dash(student.fathers_name || student.guardian_name),
          sectionKey(student.class_name, student.section_name),
          genderOf(student),
          dash(contactFor(student)),
        ]),
      },
    ],
    notes: rows.length === 0 ? ['No admission was recorded in the chosen dates.'] : [],
  };
}

function withdrawnRegister(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const rows = bundle.students
    .filter((student) => hasLeft(student) && inStudentScope(student, filters))
    .filter((student) => (!filters.dateFrom && !filters.dateTo ? true : inDateWindow(student.leaving_date, filters)))
    .sort((a, b) => day(b.leaving_date).localeCompare(day(a.leaving_date)));

  const passedOut = rows.filter((student) => student.status === 'promoted').length;

  return {
    title: 'Withdrawn / Pass-Out Register',
    subtitle: filters.className ? `Students who left ${filters.className}` : 'Every student who has left the school',
    filters: filterLine(filters),
    kpis: [
      { label: 'Students listed', value: String(rows.length) },
      { label: 'Inactive', value: String(rows.length - passedOut) },
      { label: 'Pass out', value: String(passedOut) },
      { label: 'With a leaving date', value: String(rows.filter((student) => !blank(student.leaving_date)).length) },
    ],
    sections: [{
      head: ['#', 'Adm no.', 'Student', 'Father / guardian', 'Class · Section', 'Status', 'Left on', 'Reason', 'SLC no.', 'Remarks'],
      rows: rows.map((student, index) => [
        index + 1,
        student.admission_number,
        student.full_name,
        dash(student.fathers_name || student.guardian_name),
        sectionKey(student.class_name, student.section_name),
        statusLabel(student),
        day(student.leaving_date) || '—',
        dash(student.leaving_reason),
        dash(student.slc_serial_number || student.leaving_certificate_number),
        dash(student.leaving_remarks),
      ]),
    }],
    notes: [
      rows.length === 0 ? 'No student has left in the chosen dates.' : '',
      'A student is listed here when their record is marked Inactive or Pass Out, whether they were withdrawn from the roster or promoted out of the final class.',
    ].filter(Boolean),
  };
}

function totalStrength(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const roster = activeRoster(bundle, filters);
  const groups = rosterByClass(roster);

  const rows: (string | number)[][] = groups.map((group) => {
    const boys = group.students.filter((student) => genderOf(student) === 'Boy').length;
    const girls = group.students.filter((student) => genderOf(student) === 'Girl').length;
    return [group.className, group.sectionName || '—', boys, girls, group.students.length];
  });

  const byClass = countBy(roster, (student) => student.class_name);
  const classRows: (string | number)[][] = Array.from(byClass.entries())
    .sort((a, b) => a[0].localeCompare(b[0], undefined, { numeric: true }))
    .map(([className, count]) => {
      const students = roster.filter((student) => student.class_name === className);
      return [
        className,
        students.filter((student) => genderOf(student) === 'Boy').length,
        students.filter((student) => genderOf(student) === 'Girl').length,
        count,
      ];
    });

  const boys = roster.filter((student) => genderOf(student) === 'Boy').length;
  const girls = roster.filter((student) => genderOf(student) === 'Girl').length;

  return {
    title: 'Students Total Strength',
    subtitle: filters.className ? `Active strength of ${filters.className}` : 'Active strength of the whole school',
    filters: filterLine(filters),
    kpis: [
      { label: 'Total active', value: String(roster.length) },
      { label: 'Boys', value: String(boys) },
      { label: 'Girls', value: String(girls) },
      { label: 'Class · sections', value: String(groups.length) },
    ],
    sections: [
      {
        title: 'Class and section-wise strength',
        head: ['Class', 'Section', 'Boys', 'Girls', 'Total'],
        rows,
        foot: ['Total', '—', boys, girls, roster.length],
      },
      {
        title: 'Class totals',
        head: ['Class', 'Boys', 'Girls', 'Total'],
        rows: classRows,
      },
    ],
    notes: [
      'Only students whose record is marked Active are counted, so a child who has left is not carried in the strength.',
      roster.length === 0 ? 'No active student matches these filters.' : '',
    ].filter(Boolean),
  };
}

function phoneBook(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const roster = activeRoster(bundle, filters);
  const groups = rosterByClass(roster);

  const sections: ReportSection[] = groups.map((group) => ({
    title: `${sectionKey(group.className, group.sectionName)} — ${group.students.length} student${group.students.length === 1 ? '' : 's'}`,
    head: ['#', 'Student', 'Father / guardian', 'WhatsApp / phone', 'Area', 'Address'],
    rows: group.students.map((student, index) => [
      index + 1,
      student.full_name,
      dash(student.fathers_name || student.guardian_name),
      dash(contactFor(student)),
      dash(student.area),
      dash(addressFor(student)),
    ]),
  }));

  return {
    title: "Student's Phone Book",
    subtitle: filters.className ? `Directory for ${filters.className}` : 'Class-wise contact directory for the whole school',
    filters: filterLine(filters),
    kpis: [
      { label: 'Students listed', value: String(roster.length) },
      { label: 'With a number', value: String(roster.filter((student) => contactFor(student) !== '').length) },
      { label: 'No number on record', value: String(roster.filter((student) => contactFor(student) === '').length) },
      { label: 'Classes covered', value: String(groups.length) },
    ],
    sections: sections.length ? sections : [{ head: ['#', 'Student', 'Father / guardian', 'WhatsApp / phone', 'Area', 'Address'], rows: [] }],
    notes: [
      'The WhatsApp number is shown first, then the messaging number, guardian phone and father contact number, so the office always gets the number the family actually answers.',
      roster.some((student) => contactFor(student) === '') ? 'A dash means no contact number is on the record for that child. Add one on the student\u2019s admission form.' : '',
    ].filter(Boolean),
  };
}

function familySiblings(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  // Siblings are matched on the shared family signals the fee rules already use — the
  // guardian phone, the father's CNIC and the father's name — so this directory and the
  // sibling discount can never disagree about who is a brother or sister.
  const scoped = bundle.students.filter((student) => inStudentScope(student, filters));
  const groups = findSiblingGroups(scoped).sort((a, b) => b.students.length - a.students.length);
  const families = groups.filter((group) => group.students.length > 1);
  const singles = groups.filter((group) => group.students.length === 1);

  const familyRows: (string | number)[][] = [];
  families.forEach((group, familyIndex) => {
    const ordered = [...group.students].sort(compareRoster);
    ordered.forEach((student, childIndex) => {
      familyRows.push([
        familyIndex + 1,
        childIndex + 1,
        student.full_name,
        student.admission_number,
        sectionKey(student.class_name, student.section_name),
        statusLabel(student),
      ]);
    });
  });

  const siblingChildren = families.reduce((sum, group) => sum + group.students.length, 0);

  return {
    title: 'Family & Siblings Master Directory',
    subtitle: filters.className ? `Families with a child in ${filters.className}` : 'Every enrolled family with two or more children in the school',
    filters: filterLine(filters),
    kpis: [
      { label: 'Families with siblings', value: String(families.length) },
      { label: 'Children in those families', value: String(siblingChildren) },
      { label: 'Largest family', value: String(families[0]?.students.length ?? 0) },
      { label: 'Single-child families', value: String(singles.length) },
    ],
    sections: [
      {
        title: 'Families with two or more children',
        head: ['Family', 'Child', 'Student', 'Adm no.', 'Class · Section', 'Status'],
        rows: familyRows,
      },
      {
        title: 'Single-child families',
        head: ['#', 'Student', 'Adm no.', 'Class · Section', 'Status', 'Contact'],
        rows: singles
          .flatMap((group) => group.students)
          .sort(compareRoster)
          .map((student, index) => [
            index + 1,
            student.full_name,
            student.admission_number,
            sectionKey(student.class_name, student.section_name),
            statusLabel(student),
            dash(contactFor(student)),
          ]),
      },
    ],
    notes: [
      'Children are grouped as a family when they share a guardian phone, a father CNIC or a father name on their records, the same signals the sibling discount rules use.',
      families.length === 0 ? 'No family on the current roll has more than one child in the school.' : '',
    ].filter(Boolean),
  };
}

function areaBirthdays(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const roster = activeRoster(bundle, filters);
  const month = filters.month || currentMonthNumber();
  const monthIndex = Number(month) - 1;
  const year = filters.year || String(new Date().getFullYear());

  const areaGroups = new Map<string, Student[]>();
  for (const student of roster) {
    const area = (student.area ?? '').trim() || 'Area not recorded';
    areaGroups.set(area, [...(areaGroups.get(area) ?? []), student]);
  }

  const areaSections: ReportSection[] = Array.from(areaGroups.entries())
    .sort((a, b) => a[0].localeCompare(b[0]))
    .map(([area, students]) => ({
      title: `${area} — ${students.length} student${students.length === 1 ? '' : 's'}`,
      head: ['#', 'Student', 'Class · Section', 'Father / guardian', 'Contact', 'Address'],
      rows: students.sort(compareRoster).map((student, index) => [
        index + 1,
        student.full_name,
        sectionKey(student.class_name, student.section_name),
        dash(student.fathers_name || student.guardian_name),
        dash(contactFor(student)),
        dash(addressFor(student)),
      ]),
    }));

  const birthdays = roster
    .filter((student) => day(student.date_of_birth).slice(5, 7) === month.padStart(2, '0'))
    .sort((a, b) => day(a.date_of_birth).slice(8, 10).localeCompare(day(b.date_of_birth).slice(8, 10)));

  const birthdayRows = birthdays.map((student, index) => {
    const key = day(student.date_of_birth);
    const onBirthday = new Date(`${year}-${key.slice(5, 10)}T00:00:00`);
    const turning = ageParts(key, onBirthday)?.years ?? 0;
    return [
      index + 1,
      `${Number(key.slice(8, 10))} ${MONTH_NAMES[monthIndex] ?? ''}`,
      student.full_name,
      sectionKey(student.class_name, student.section_name),
      key || '—',
      turning,
      dash(contactFor(student)),
    ];
  });

  const areasCovered = Array.from(areaGroups.keys()).filter((area) => area !== 'Area not recorded').length;

  return {
    title: 'Area / Locality & Monthly Birthdays List',
    subtitle: `Students by area, and birthdays in ${MONTH_NAMES[monthIndex] ?? month} ${year}`,
    filters: filterLine(filters),
    kpis: [
      { label: 'Students listed', value: String(roster.length) },
      { label: 'Areas covered', value: String(areasCovered) },
      { label: 'Birthdays this month', value: String(birthdays.length) },
      { label: 'No date of birth', value: String(roster.filter((student) => blank(student.date_of_birth)).length) },
    ],
    sections: [
      ...areaSections,
      {
        title: `Birthdays in ${MONTH_NAMES[monthIndex] ?? month} ${year}`,
        head: ['#', 'Day', 'Student', 'Class · Section', 'Date of birth', 'Turning', 'Contact'],
        rows: birthdayRows,
      },
    ],
    notes: [
      'The area grouping is read from the residential area on each student\u2019s record, so it is useful for planning a transport route or a locality-wise survey.',
      monthIndex === new Date().getMonth() && !filters.month ? 'No month was chosen, so this month\u2019s birthdays are shown. Pick a month above to look ahead.' : '',
      birthdays.length === 0 ? `No student on the roll has a birthday in ${MONTH_NAMES[monthIndex] ?? month}.` : '',
    ].filter(Boolean),
  };
}

// ============================================================================
// PSRA — age-wise enrolment
// ============================================================================

// The Punjab Schools Reforms Authority age-wise enrolment return. Students are counted by
// their completed age in whole years on a single cut-off date, so the sheet has to name that
// date plainly. "Date to" from the filter bar is that date; with it left blank the return is
// taken as of today.
const psraCutoff = (filters: StudentReportFilters) => {
  const key = filters.dateTo || toDateKey(new Date());
  const parsed = new Date(`${key.slice(0, 10)}T00:00:00`);
  return Number.isNaN(parsed.getTime()) ? new Date() : parsed;
};

function psraAgeEnrolment(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const roster = activeRoster(bundle, filters);
  const cutoff = psraCutoff(filters);
  const cutoffKey = toDateKey(cutoff);

  // Only students with a date of birth on file can be placed in an age column; the rest are
  // counted and named, so a missing date of birth is chased rather than quietly dropped.
  const aged = roster
    .map((student) => ({ student, age: ageParts(student.date_of_birth, cutoff)?.years ?? null }))
    .filter((row): row is { student: Student; age: number } => row.age !== null);

  const missingDob = roster.length - aged.length;

  const classes = Array.from(new Set(aged.map((row) => row.student.class_name)))
    .sort((a, b) => a.localeCompare(b, undefined, { numeric: true }));

  const ages = Array.from(new Set(aged.map((row) => row.age))).sort((a, b) => a - b);

  const countFor = (className: string, age: number, gender: 'Boy' | 'Girl' | null) =>
    aged.filter((row) => row.student.class_name === className
      && row.age === age
      && (gender === null || genderOf(row.student) === gender)).length;

  const totalFor = (age: number, gender: 'Boy' | 'Girl' | null) =>
    aged.filter((row) => row.age === age && (gender === null || genderOf(row.student) === gender)).length;

  const rowTotal = (className: string, gender: 'Boy' | 'Girl' | null) =>
    aged.filter((row) => row.student.class_name === className && (gender === null || genderOf(row.student) === gender)).length;

  // Three stacked tables — boys, girls and the combined total — so the sheet can be read on
  // its own and still be totalled by hand if the office wants to.
  const buildTable = (label: string, gender: 'Boy' | 'Girl' | null): ReportSection => ({
    title: label,
    head: ['Class', ...ages.map((age) => `${age} yrs`), 'Total'],
    rows: [
      ...classes.map((className) => [
        className,
        ...ages.map((age) => countFor(className, age, gender)),
        rowTotal(className, gender),
      ]),
      ['Total', ...ages.map((age) => totalFor(age, gender)), aged.filter((row) => gender === null || genderOf(row.student) === gender).length],
    ],
  });

  const boys = aged.filter((row) => genderOf(row.student) === 'Boy').length;
  const girls = aged.filter((row) => genderOf(row.student) === 'Girl').length;

  return {
    title: 'PSRA Age-Wise Enrolment Report',
    subtitle: filters.className ? `Age-wise enrolment for ${filters.className}` : 'Age-wise enrolment of the whole school',
    filters: filterLine(filters, [`Cut-off date: ${cutoffKey}`, `Age columns: ${ages.length ? `${ages[0]} to ${ages[ages.length - 1]} years` : 'none'}`]),
    kpis: [
      { label: 'Students counted', value: String(aged.length) },
      { label: 'Boys', value: String(boys) },
      { label: 'Girls', value: String(girls) },
      { label: 'Age columns', value: ages.length ? `${ages[0]}–${ages[ages.length - 1]}` : '—' },
      { label: 'Cut-off date', value: cutoffKey },
    ],
    sections: ages.length
      ? [buildTable('Boys', 'Boy'), buildTable('Girls', 'Girl'), buildTable('Boys and girls combined', null)]
      : [{ head: ['Class', 'Total'], rows: [] }],
    notes: [
      `Every student is counted once, by the age they had completed in whole years on ${cutoffKey}. Set the "Date to" filter to change the cut-off date; with it blank the report is taken as of today.`,
      'Ages are worked out from the date of birth on the admission record. The age columns run from the youngest to the oldest student actually on the roll, so the sheet never carries an empty column.',
      missingDob > 0 ? `${missingDob} active student${missingDob === 1 ? ' has' : 's have'} no date of birth on file and ${missingDob === 1 ? 'is' : 'are'} not counted in any age column. Fill the date of birth in on the admission form so the return is complete.` : '',
      aged.length === 0 ? 'No student with a date of birth matches these filters, so there is no age to report.' : '',
    ].filter(Boolean),
  };
}

// ============================================================================
// Category 2 — Documents & leaving certificate audits
// ============================================================================

// The four papers the office chases. A document counts as handed in when the office typed
// anything that is not a plain "pending" or "not received" note.
const DOCUMENT_CHECKS: { key: keyof Student; label: string }[] = [
  { key: 'submitted_photos', label: 'Photo' },
  { key: 'submitted_b_form', label: 'B-Form' },
  { key: 'submitted_father_cnic', label: 'Father CNIC' },
  { key: 'submitted_previous_tc', label: 'Previous SLC / TC' },
];

const missingDocumentsFor = (student: Student) =>
  DOCUMENT_CHECKS
    .filter((check) => !documentReceived(student[check.key] as string | null | undefined))
    .map((check) => check.label);

function submittedDocuments(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const roster = activeRoster(bundle, filters);
  const complete = roster.filter((student) => missingDocumentsFor(student).length === 0);

  return {
    title: 'Submitted Documents List',
    subtitle: filters.className ? `Complete document records in ${filters.className}` : 'Students whose paperwork is complete',
    filters: filterLine(filters),
    kpis: [
      { label: 'Complete records', value: String(complete.length) },
      { label: 'Still incomplete', value: String(roster.length - complete.length) },
      { label: 'Active students checked', value: String(roster.length) },
    ],
    sections: [{
      head: ['#', 'Adm no.', 'Student', 'Class · Section', 'Photo', 'B-Form', 'Father CNIC', 'Previous SLC', 'Contact'],
      rows: complete.map((student, index) => [
        index + 1,
        student.admission_number,
        student.full_name,
        sectionKey(student.class_name, student.section_name),
        'Received',
        'Received',
        'Received',
        'Received',
        dash(contactFor(student)),
      ]),
    }],
    notes: [
      'A document is treated as received once the office has written a note against it that is not "pending" or "not received".',
      complete.length === 0 ? 'No student currently has all four papers on record. See the Missing Documents Audit for who is outstanding.' : '',
    ].filter(Boolean),
  };
}

function missingDocuments(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const roster = activeRoster(bundle, filters);
  const flagged = roster
    .map((student) => ({ student, missing: missingDocumentsFor(student) }))
    .filter((row) => row.missing.length > 0)
    .sort((a, b) => b.missing.length - a.missing.length || compareRoster(a.student, b.student));

  const byItem = DOCUMENT_CHECKS.map((check) => ({
    label: check.label,
    count: flagged.filter((row) => row.missing.includes(check.label)).length,
  }));

  return {
    title: 'Missing Documents Audit',
    subtitle: filters.className ? `Outstanding paperwork in ${filters.className}` : 'Students with paperwork still outstanding',
    filters: filterLine(filters),
    kpis: [
      { label: 'Students with a gap', value: String(flagged.length) },
      { label: 'Items outstanding', value: String(flagged.reduce((sum, row) => sum + row.missing.length, 0)) },
      { label: 'Complete records', value: String(roster.length - flagged.length) },
    ],
    sections: [
      {
        title: 'Outstanding items at a glance',
        head: ['Document', 'Students missing it'],
        rows: byItem.map((item) => [item.label, item.count]),
      },
      {
        title: 'Students to chase',
        head: ['#', 'Adm no.', 'Student', 'Class · Section', 'Missing', 'Father / guardian', 'Contact'],
        rows: flagged.map((row, index) => [
          index + 1,
          row.student.admission_number,
          row.student.full_name,
          sectionKey(row.student.class_name, row.student.section_name),
          row.missing.join(', '),
          dash(row.student.fathers_name || row.student.guardian_name),
          dash(contactFor(row.student)),
        ]),
      },
    ],
    notes: [
      'The four papers checked are the student photograph, the B-Form, the father\u2019s CNIC and the previous school\u2019s SLC / TC.',
      flagged.length === 0 ? 'Every active student on the current roll has all four papers on record.' : 'Send a document reminder from the student\u2019s record to ask the family for the missing papers.',
    ].filter(Boolean),
  };
}

// A leaving certificate is looked up in the certificate register first, because that is
// where the issue date and the principal's approval are recorded, and falls back to the
// serial number kept on the student's own Leaving Info.
const leavingCertificateFor = (bundle: StudentReportBundle, student: Student) =>
  bundle.certificates.find((row) =>
    row.student_id === student.id && (row.certificate_type === 'school_leaving' || row.certificate_type === 'transfer'))
  ?? null;

function slcIssuedRegister(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const leavers = bundle.students.filter((student) => hasLeft(student) && inStudentScope(student, filters));

  const rows = leavers
    .map((student) => ({ student, certificate: leavingCertificateFor(bundle, student) }))
    .filter((row) => Boolean(row.certificate) || !blank(row.student.slc_serial_number) || !blank(row.student.leaving_certificate_number))
    .filter((row) => (!filters.dateFrom && !filters.dateTo
      ? true
      : inDateWindow(row.student.leaving_date, filters) || inDateWindow(row.certificate?.issued_on, filters)))
    .sort((a, b) => day(b.certificate?.issued_on ?? b.student.leaving_date).localeCompare(day(a.certificate?.issued_on ?? a.student.leaving_date)));

  const approved = rows.filter((row) => row.certificate?.approval_status === 'approved').length;

  return {
    title: 'Leaving Certificate (SLC) Issued Register',
    subtitle: filters.className ? `Leaving certificates issued to ${filters.className}` : 'Leaving certificates issued to students who have left',
    filters: filterLine(filters),
    kpis: [
      { label: 'Certificates listed', value: String(rows.length) },
      { label: 'Approved & released', value: String(approved) },
      { label: 'Awaiting approval', value: String(rows.length - approved) },
      { label: 'Serial numbers', value: String(rows.filter((row) => !blank(row.certificate?.slc_serial_number ?? row.student.slc_serial_number)).length) },
    ],
    sections: [{
      head: ['#', 'Adm no.', 'Student', 'Class · Section', 'Left on', 'SLC no. / serial', 'Issued on', 'Approval', 'Approved by'],
      rows: rows.map((row, index) => [
        index + 1,
        row.student.admission_number,
        row.student.full_name,
        sectionKey(row.student.class_name, row.student.section_name),
        day(row.student.leaving_date) || '—',
        dash(row.certificate?.slc_serial_number || row.student.slc_serial_number || row.student.leaving_certificate_number),
        day(row.certificate?.issued_on || row.student.leaving_certificate_date) || '—',
        row.certificate ? (row.certificate.approval_status === 'approved' ? 'Approved' : 'Pending') : 'Serial on record',
        dash(row.certificate?.approved_by),
      ]),
    }],
    notes: [
      'A certificate is only released to the family portal once an administrator approves it, so an unapproved row is still sitting with the office.',
      rows.length === 0 ? 'No leaving certificate has been issued for the chosen filters. The SLC Not Issued List shows who is waiting.' : '',
    ].filter(Boolean),
  };
}

function slcNotIssued(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const leavers = bundle.students.filter((student) => hasLeft(student) && inStudentScope(student, filters));

  const awaiting = leavers
    .map((student) => ({ student, certificate: leavingCertificateFor(bundle, student) }))
    .filter((row) => !row.certificate && blank(row.student.slc_serial_number) && blank(row.student.leaving_certificate_number))
    .filter((row) => (!filters.dateFrom && !filters.dateTo ? true : inDateWindow(row.student.leaving_date, filters)))
    .sort((a, b) => day(b.student.leaving_date).localeCompare(day(a.student.leaving_date)));

  const passedOut = awaiting.filter((row) => row.student.status === 'promoted').length;

  return {
    title: 'Leaving Certificate (SLC) Not Issued List',
    subtitle: filters.className ? `Outstanding leaving certificates for ${filters.className}` : 'Students who have left and are still waiting for a certificate',
    filters: filterLine(filters),
    kpis: [
      { label: 'Awaiting an SLC', value: String(awaiting.length) },
      { label: 'Passed out', value: String(passedOut) },
      { label: 'Inactive', value: String(awaiting.length - passedOut) },
      { label: 'With a contact number', value: String(awaiting.filter((row) => contactFor(row.student) !== '').length) },
    ],
    sections: [{
      head: ['#', 'Adm no.', 'Student', 'Father / guardian', 'Class · Section', 'Left on', 'Reason', 'Contact', 'Follow-up note'],
      rows: awaiting.map((row, index) => [
        index + 1,
        row.student.admission_number,
        row.student.full_name,
        dash(row.student.fathers_name || row.student.guardian_name),
        sectionKey(row.student.class_name, row.student.section_name),
        day(row.student.leaving_date) || '—',
        dash(row.student.leaving_reason),
        dash(contactFor(row.student)),
        '',
      ]),
    }],
    notes: [
      'A student drops off this list as soon as a leaving certificate is issued from the Certificates screen and a serial number is recorded.',
      awaiting.length === 0 ? 'Every student who has left already has a leaving certificate on record.' : '',
    ].filter(Boolean),
  };
}

// ============================================================================
// Category 3 — Attendance, gate pass & diagnostics
// ============================================================================

function attendanceSheetBlank(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const roster = activeRoster(bundle, filters);
  const groups = rosterByClass(roster);
  const daysInMonth = filters.month ? new Date(Number(filters.year || new Date().getFullYear()), Number(filters.month), 0).getDate() : 31;
  const dayLabels = Array.from({ length: daysInMonth }, (_, index) => String(index + 1));

  const sections: ReportSection[] = groups.map((group) => ({
    title: `${sectionKey(group.className, group.sectionName)} — ${group.students.length} student${group.students.length === 1 ? '' : 's'}`,
    head: ['#', 'Roll no.', 'Student name', ...dayLabels],
    rows: group.students.map((student, index) => [
      index + 1,
      rollLabel(student),
      student.full_name,
      ...dayLabels.map(() => ''),
    ]),
  }));

  return {
    title: 'Monthly Attendance Sheet (Blank)',
    subtitle: `${filters.month ? `${MONTH_NAMES[Number(filters.month) - 1] ?? filters.month} ${filters.year || ''}`.trim() : 'Blank register'} — ${groups.length} class · section${groups.length === 1 ? '' : 's'}`,
    filters: filterLine(filters),
    kpis: [
      { label: 'Class · sections', value: String(groups.length) },
      { label: 'Students', value: String(roster.length) },
      { label: 'Days on the sheet', value: String(daysInMonth) },
      { label: 'Printed size', value: 'A4 landscape' },
    ],
    sections: sections.length ? sections : [{ head: ['#', 'Roll no.', 'Student name', ...dayLabels], rows: [] }],
    notes: [
      'The sheet is deliberately left empty: mark P for present, A for absent, L for leave and HD for a half day in the box under each date.',
      'Every page carries one class and section, so it can be handed straight to the class teacher and filed in the register at the end of the month.',
    ],
  };
}

function attendanceSummary(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const roster = activeRoster(bundle, filters);
  const ids = new Set(roster.map((student) => student.id));
  const marks = marksFor(bundle, filters, ids);
  const byStudent = new Map<string, { status: string }[]>();
  for (const mark of marks) byStudent.set(mark.student_id, [...(byStudent.get(mark.student_id) ?? []), mark]);

  const groups = rosterByClass(roster);
  const overall = tallyMarks(marks);

  const sections: ReportSection[] = groups.map((group) => {
    const rows = group.students.map((student, index) => {
      const tally = tallyMarks(byStudent.get(student.id) ?? []);
      return [
        index + 1,
        rollLabel(student),
        student.full_name,
        tally.present,
        tally.absent,
        tally.leave,
        tally.halfDay,
        tally.late,
        tally.marked,
        `${percentageOf(tally)}%`,
      ];
    });
    const groupTally = tallyMarks(group.students.flatMap((student) => byStudent.get(student.id) ?? []));
    return {
      title: `${sectionKey(group.className, group.sectionName)} — ${percentageOf(groupTally)}% overall`,
      head: ['#', 'Roll no.', 'Student', 'Present', 'Absent', 'Leave', 'Half day', 'Late', 'Days marked', 'Attendance %'],
      rows,
      foot: ['', '', 'Section total', groupTally.present, groupTally.absent, groupTally.leave, groupTally.halfDay, groupTally.late, groupTally.marked, `${percentageOf(groupTally)}%`],
    };
  });

  return {
    title: 'Students Attendance Summary',
    subtitle: filters.className ? `Attendance summary for ${filters.className}` : 'Attendance summary for the whole school',
    filters: filterLine(filters),
    kpis: [
      { label: 'Students listed', value: String(roster.length) },
      { label: 'Days marked', value: String(overall.marked) },
      { label: 'School average', value: `${percentageOf(overall)}%` },
      { label: 'Below the line', value: `${LOW_ATTENDANCE}%` },
    ],
    sections: sections.length ? sections : [{ head: ['#', 'Roll no.', 'Student', 'Present', 'Absent', 'Leave', 'Half day', 'Late', 'Days marked', 'Attendance %'], rows: [] }],
    notes: [
      'A day the child was on approved leave is left out of the percentage, so leave never drags a child below the line.',
      'A late mark and a half day both count as half a day present, which is how the class register is read by hand.',
      marks.length === 0 ? 'No attendance has been marked in the chosen period.' : '',
      capNote(bundle),
    ].filter(Boolean),
  };
}

function attendanceMonthwise(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const roster = activeRoster(bundle, filters);
  const ids = new Set(roster.map((student) => student.id));
  const marks = marksFor(bundle, filters, ids);

  const monthKeys = Array.from(new Set(marks.map((mark) => day(mark.attendance_date).slice(0, 7)))).sort();
  const byStudent = new Map<string, { status: string; attendance_date: string }[]>();
  for (const mark of marks) byStudent.set(mark.student_id, [...(byStudent.get(mark.student_id) ?? []), mark]);

  const groups = rosterByClass(roster);

  const sections: ReportSection[] = groups.map((group) => ({
    title: sectionKey(group.className, group.sectionName),
    head: ['#', 'Student', ...monthKeys.map(monthLabel), 'Marked', 'Overall %'],
    rows: group.students.map((student, index) => {
      const mine = byStudent.get(student.id) ?? [];
      const tally = tallyMarks(mine);
      const monthCells = monthKeys.map((key) => {
        const monthTally = tallyMarks(mine.filter((mark) => day(mark.attendance_date).slice(0, 7) === key));
        if (monthTally.marked === 0) return '—';
        return `${percentageOf(monthTally)}%`;
      });
      return [index + 1, student.full_name, ...monthCells, tally.marked, `${percentageOf(tally)}%`];
    }),
  }));

  return {
    title: 'Students Attendance Summary (Month-Wise)',
    subtitle: filters.className ? `Month-by-month attendance for ${filters.className}` : 'Month-by-month attendance for the whole school',
    filters: filterLine(filters),
    kpis: [
      { label: 'Students listed', value: String(roster.length) },
      { label: 'Months covered', value: String(monthKeys.length) },
      { label: 'Days marked', value: String(marks.length) },
      { label: 'Printed size', value: 'A4 landscape' },
    ],
    sections: sections.length ? sections : [{ head: ['#', 'Student'], rows: [] }],
    notes: [
      monthKeys.length === 0 ? 'No attendance has been marked in the chosen period, so there is no month to break down.' : `Each cell is the student\u2019s attendance percentage for that month: ${monthKeys.map(monthLabel).join(', ')}.`,
      'Leave days are excluded from the percentage, and a late mark or half day counts as half a day present.',
      capNote(bundle),
    ].filter(Boolean),
  };
}

function chronicAbsentees(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const roster = activeRoster(bundle, filters);
  const ids = new Set(roster.map((student) => student.id));
  const marks = marksFor(bundle, filters, ids);
  const byStudent = new Map<string, { status: string; attendance_date: string }[]>();
  for (const mark of marks) byStudent.set(mark.student_id, [...(byStudent.get(mark.student_id) ?? []), mark]);

  const flagged = roster
    .map((student) => {
      const mine = byStudent.get(student.id) ?? [];
      const tally = tallyMarks(mine);
      return { student, tally, percentage: percentageOf(tally), run: longestAbsenceRun(mine) };
    })
    .filter((row) => row.tally.marked > 0 && (row.percentage < LOW_ATTENDANCE || row.run >= CONSECUTIVE_LIMIT))
    .sort((a, b) => a.percentage - b.percentage || b.run - a.run);

  const low = flagged.filter((row) => row.percentage < LOW_ATTENDANCE).length;
  const longRuns = flagged.filter((row) => row.run >= CONSECUTIVE_LIMIT).length;

  return {
    title: 'Chronic Absentees & Low-Attendance Alert',
    subtitle: filters.className ? `Students needing attention in ${filters.className}` : `Students below ${LOW_ATTENDANCE}% or absent ${CONSECUTIVE_LIMIT}+ days in a row`,
    filters: filterLine(filters, [`Alert line: below ${LOW_ATTENDANCE}%`]),
    kpis: [
      { label: 'Students flagged', value: String(flagged.length) },
      { label: `Below ${LOW_ATTENDANCE}%`, value: String(low) },
      { label: `${CONSECUTIVE_LIMIT}+ absent in a row`, value: String(longRuns) },
      { label: 'Students checked', value: String(roster.filter((student) => (byStudent.get(student.id) ?? []).length > 0).length) },
    ],
    sections: [
      {
        title: `Below ${LOW_ATTENDANCE}% attendance`,
        head: ['#', 'Adm no.', 'Student', 'Class · Section', 'Present', 'Absent', 'Days marked', 'Attendance %', 'Longest absent run', 'Contact'],
        rows: flagged.filter((row) => row.percentage < LOW_ATTENDANCE).map((row, index) => [
          index + 1,
          row.student.admission_number,
          row.student.full_name,
          sectionKey(row.student.class_name, row.student.section_name),
          row.tally.present,
          row.tally.absent,
          row.tally.marked,
          `${row.percentage}%`,
          row.run,
          dash(contactFor(row.student)),
        ]),
      },
      {
        title: `${CONSECUTIVE_LIMIT} or more school days missed in a row`,
        head: ['#', 'Adm no.', 'Student', 'Class · Section', 'Longest run', 'Absent days', 'Attendance %', 'Contact'],
        rows: flagged.filter((row) => row.run >= CONSECUTIVE_LIMIT).map((row, index) => [
          index + 1,
          row.student.admission_number,
          row.student.full_name,
          sectionKey(row.student.class_name, row.student.section_name),
          row.run,
          row.tally.absent,
          `${row.percentage}%`,
          dash(contactFor(row.student)),
        ]),
      },
    ],
    notes: [
      'A run is counted from the register in date order: a present, leave or late mark breaks it, so only a genuine unbroken absence is flagged.',
      'Approved leave is not counted as absence, so a child who was away with permission is not chased.',
      flagged.length === 0 ? 'Nobody on the roll is below the line or has missed three school days in a row in the chosen period.' : '',
      capNote(bundle),
    ].filter(Boolean),
  };
}

function gatePassRegister(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  // The gate pass table records who left and when, but not the class: the name, class and
  // section are read from the student roster, so a pass is always filed under the class the
  // child was actually in.
  const roster = new Map(bundle.students.map((student) => [student.id, student]));

  const rows = bundle.gatePasses
    .map((pass) => ({ pass, student: roster.get(pass.student_id) ?? null }))
    .filter((row) => (!filters.className || row.student?.class_name === filters.className))
    .filter((row) => (!filters.sectionName || (row.student?.section_name ?? '') === filters.sectionName))
    .filter((row) => (!filters.dateFrom && !filters.dateTo ? true : inDateWindow(row.pass.leave_date, filters)))
    .sort((a, b) => day(b.pass.leave_date).localeCompare(day(a.pass.leave_date)));

  const exitTime = (value: string | null) => {
    const key = value ?? '';
    if (!key) return '—';
    const parsed = new Date(key);
    if (Number.isNaN(parsed.getTime())) return key.slice(11, 16) || key;
    return parsed.toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit' });
  };

  const inPerson = rows.filter((row) => row.pass.request_mode === 'In-Person').length;

  return {
    title: 'Half-Day Gate Pass & Early Leave Register',
    subtitle: filters.className ? `Early departures from ${filters.className}` : 'The security log of early departures',
    filters: filterLine(filters),
    kpis: [
      { label: 'Gate passes', value: String(rows.length) },
      { label: 'In person', value: String(inPerson) },
      { label: 'Phone call', value: String(rows.length - inPerson) },
      { label: 'Students involved', value: String(new Set(rows.map((row) => row.pass.student_id)).size) },
    ],
    sections: [{
      head: ['#', 'Date', 'Gate pass no.', 'Student', 'Class · Section', 'Exit time', 'Request', 'Reason', 'Collected by', 'Guardian CNIC', 'Approved by', 'Signature'],
      rows: rows.map((row, index) => [
        index + 1,
        day(row.pass.leave_date) || '—',
        dash(row.pass.gate_pass_id),
        dash(row.student?.full_name),
        row.student ? sectionKey(row.student.class_name, row.student.section_name) : '—',
        exitTime(row.pass.exit_time),
        dash(row.pass.request_mode),
        dash(row.pass.reason),
        dash(row.pass.receiver_name),
        dash(row.pass.receiver_cnic),
        dash(row.pass.approved_by),
        '',
      ]),
    }],
    notes: [
      'Every row is a half-day gate pass: attendance for that child is marked half day automatically, and the parent is notified when the pass is issued.',
      'The signature column is left blank so the person collecting the child signs at the gate.',
      rows.length === 0 ? 'No early departure was recorded in the chosen dates.' : '',
    ].filter(Boolean),
  };
}

function ageEligibility(bundle: StudentReportBundle, filters: StudentReportFilters): ReportModel {
  const roster = activeRoster(bundle, filters);
  const today = new Date();
  const cutoffYear = Number(filters.year) || today.getFullYear();
  // The board works to a cut-off age on a fixed date, so the age is shown as it will be on
  // 31 March of the chosen year as well as today. The board's own cut-off age is not
  // invented here: the office compares the figures against the current board circular.
  const cutoff = new Date(`${cutoffYear}-03-31T00:00:00`);

  const rows = roster
    .map((student) => ({
      student,
      now: ageParts(student.date_of_birth, today),
      atCutoff: ageParts(student.date_of_birth, cutoff),
    }))
    .sort((a, b) => (b.now?.years ?? -1) - (a.now?.years ?? -1) || compareRoster(a.student, b.student));

  const boardClasses = rows.filter((row) => ['9', '10'].some((cls) => row.student.class_name.replace(/\D/g, '') === cls));

  return {
    title: 'Student Age & Board Eligibility Audit',
    subtitle: filters.className ? `Ages in ${filters.className}` : 'Exact age of every active student',
    filters: filterLine(filters, [`Age on 31 March ${cutoffYear}`]),
    kpis: [
      { label: 'Students listed', value: String(rows.length) },
      { label: 'With a date of birth', value: String(rows.filter((row) => row.now).length) },
      { label: 'Missing a date of birth', value: String(rows.filter((row) => !row.now).length) },
      { label: 'Board classes (9–10)', value: String(boardClasses.length) },
    ],
    sections: [
      {
        title: 'Age audit',
        head: ['#', 'Adm no.', 'Student', 'Class · Section', 'Date of birth', 'Age today', 'Age years', 'Age on 31 March', 'Board class'],
        rows: rows.map((row, index) => [
          index + 1,
          row.student.admission_number,
          row.student.full_name,
          sectionKey(row.student.class_name, row.student.section_name),
          day(row.student.date_of_birth) || 'Not recorded',
          ageLabel(row.now),
          row.now ? row.now.years : '—',
          ageLabel(row.atCutoff),
          ['9', '10'].some((cls) => row.student.class_name.replace(/\D/g, '') === cls) ? 'Yes' : '—',
        ]),
      },
    ],
    notes: [
      `Ages are worked out from the date of birth on the admission record, measured today and again on 31 March ${cutoffYear}, which is the date boards usually take the age on.`,
      rows.some((row) => !row.now) ? 'A student with "Not recorded" has no date of birth on file — fill it in on the admission form before a board registration is filed.' : '',
      boardClasses.length > 0 ? `${boardClasses.length} student${boardClasses.length === 1 ? '' : 's'} in class 9 or 10: check each age against the current board circular before submitting the registration.` : '',
    ].filter(Boolean),
  };
}

// ============================================================================
// Entry point
// ============================================================================

export function buildStudentReport(
  id: StudentReportId,
  bundle: StudentReportBundle,
  filters: StudentReportFilters,
): ReportModel {
  switch (id) {
    case 'admission-withdraw-register': return admissionWithdrawRegister(bundle, filters);
    case 'new-admissions': return newAdmissions(bundle, filters);
    case 'withdrawn-register': return withdrawnRegister(bundle, filters);
    case 'total-strength': return totalStrength(bundle, filters);
    case 'phone-book': return phoneBook(bundle, filters);
    case 'family-siblings': return familySiblings(bundle, filters);
    case 'area-birthdays': return areaBirthdays(bundle, filters);
    case 'psra-age-enrolment': return psraAgeEnrolment(bundle, filters);
    case 'submitted-documents': return submittedDocuments(bundle, filters);
    case 'missing-documents': return missingDocuments(bundle, filters);
    case 'slc-issued': return slcIssuedRegister(bundle, filters);
    case 'slc-not-issued': return slcNotIssued(bundle, filters);
    case 'attendance-sheet-blank': return attendanceSheetBlank(bundle, filters);
    case 'attendance-summary': return attendanceSummary(bundle, filters);
    case 'attendance-monthwise': return attendanceMonthwise(bundle, filters);
    case 'chronic-absentees': return chronicAbsentees(bundle, filters);
    case 'gate-pass-register': return gatePassRegister(bundle, filters);
    case 'age-eligibility': return ageEligibility(bundle, filters);
  }
}

export const studentReportFileName = (id: StudentReportId, model: ReportModel) =>
  reportFileName('schooldesk-student-report', id, model);

export const studentReportCsv = (model: ReportModel) => reportCsv(model);
