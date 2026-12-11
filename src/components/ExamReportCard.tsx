import { Printer } from 'lucide-react';
import type { AttendanceSummary } from '@/lib/attendance';
import type { ExamType, StudentResult } from '@/lib/exams';
import type { ConditionalPass } from '@/lib/examExtras';
import type { Student } from '@/lib/schoolTypes';
import { usePrintSheet } from '@/lib/usePrintSheet';
import { ExamReportCardSheet } from '@/components/ExamReportCardSheet';

// The report card is portalled to <body> so printing produces the document only,
// never the surrounding app screens. The sheet itself is shared with the bulk
// "Print Report Cards" flow, so a single card and a class set print identically.
export function ExamReportCard({ student, exam, result, summary, schoolDays, conditional, remark }: {
  student: Student;
  exam: ExamType;
  result: StudentResult;
  summary: AttendanceSummary;
  schoolDays: number;
  conditional: ConditionalPass | null;
  remark: string;
}) {
  const printSheet = usePrintSheet(true, (
    <ExamReportCardSheet
      student={student}
      exam={exam}
      result={result}
      summary={summary}
      schoolDays={schoolDays}
      conditional={conditional}
      remark={remark}
    />
  ));

  return (
    <>
      <button className="secondary-button" onClick={() => window.print()}><Printer size={15} /> Print report card</button>
      {printSheet}
    </>
  );
}
