import { useCallback, useMemo, useRef, useState } from 'react';
import { AlertCircle, CheckCircle2, Info, Keyboard, Loader as Loader2, QrCode, ScanLine, XCircle } from 'lucide-react';
import { QrScannerModal } from '@/components/QrScannerModal';
import { scanStudentAttendance } from '@/lib/qrAttendance';
import { parseQrValue } from '@/lib/qrPayload';
import type { Student } from '@/lib/schoolTypes';

type ScanEntry = {
  key: string;
  at: string;
  tone: 'ok' | 'info' | 'error';
  title: string;
  detail: string;
};

const clockOf = (date: Date) => date.toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit', second: '2-digit' });

// A phone pointed at a card is the quickest way to take the register. The screen only
// sends the scanned text to the school server and shows what comes back; the server
// decides whether this account may mark attendance at all and whether a teacher is
// reaching outside their own classes. The last section of the screen lists the day as it
// stands, so a scan that was refused is obvious rather than silent.
export function ScanAttendanceTab({ students, date, onDateChange, storedMarks, onMarked, onToast }: {
  students: Student[];
  date: string;
  onDateChange: (value: string) => void;
  storedMarks: Map<string, string>;
  onMarked: () => Promise<void> | void;
  onToast: (message: string) => void;
}) {
  const [scanning, setScanning] = useState(false);
  const [busy, setBusy] = useState(false);
  const [log, setLog] = useState<ScanEntry[]>([]);
  const [manual, setManual] = useState('');
  const busyRef = useRef(false);

  const studentById = useMemo(() => new Map(students.map((student) => [student.id, student])), [students]);

  const markedToday = useMemo(() => {
    let present = 0;
    let other = 0;
    for (const status of storedMarks.values()) {
      if (status === 'present') present += 1;
      else other += 1;
    }
    return { present, other, total: storedMarks.size };
  }, [storedMarks]);

  const push = (entry: ScanEntry) => {
    setLog((current) => {
      // A card held under the camera produces repeated reads; the entry for a student is
      // replaced in place so the list stays one line per person.
      const without = current.filter((row) => row.key !== entry.key);
      return [entry, ...without].slice(0, 40);
    });
  };

  const handleCode = useCallback(async (text: string) => {
    if (busyRef.current) return;
    const payload = parseQrValue(text);
    if (!payload) {
      push({
        key: `bad-${Date.now()}`,
        at: clockOf(new Date()),
        tone: 'error',
        title: 'Not a school code',
        detail: 'That code was not issued by this school. Point the camera at the QR on a student ID card.',
      });
      return;
    }
    if (payload.kind === 'gate_pass') {
      push({
        key: `pass-${Date.now()}`,
        at: clockOf(new Date()),
        tone: 'info',
        title: 'This is a gate pass',
        detail: 'Gate passes are checked from the Half-Day Gate Pass screen, not the attendance register.',
      });
      return;
    }

    busyRef.current = true;
    setBusy(true);
    const result = await scanStudentAttendance(payload.id, date);
    busyRef.current = false;
    setBusy(false);

    if (!result.ok) {
      const known = studentById.get(payload.id);
      push({
        key: payload.id,
        at: clockOf(new Date()),
        tone: 'error',
        title: known ? known.full_name : 'Code refused',
        detail: result.message,
      });
      return;
    }

    push({
      key: result.studentId,
      at: clockOf(new Date()),
      tone: result.markedNow ? 'ok' : 'info',
      title: result.studentName,
      detail: `${result.className ?? '—'} · Section ${result.sectionName ?? '—'} · ${result.message}`,
    });
    if (result.markedNow) {
      onToast(`${result.studentName} marked present for ${date}.`);
      await onMarked();
    }
  }, [date, onMarked, onToast, studentById]);

  const submitManual = async () => {
    const value = manual.trim();
    if (!value) return;
    setManual('');
    await handleCode(value);
  };

  return (
    <div className="scan-attendance">
      <div className="panel scan-hero">
        <div className="scan-hero-copy">
          <span className="eyebrow">Camera attendance</span>
          <h2>Scan a student ID card</h2>
          <p>
            Point the camera at the QR code printed on a student&rsquo;s ID card. The student is marked
            present for the date below, and the entry appears on the right as soon as it is read.
          </p>
        </div>
        <div className="scan-hero-actions">
          <label className="control-field">Attendance date
            <input type="date" value={date} onChange={(event) => onDateChange(event.target.value)} />
          </label>
          <button type="button" className="primary-button scan-start" onClick={() => setScanning(true)}>
            <ScanLine size={17} /> Start scanning
          </button>
        </div>
      </div>

      <div className="scan-stats">
        <div className="scan-stat ok"><CheckCircle2 size={18} /><strong>{markedToday.present}</strong><span>Present today</span></div>
        <div className="scan-stat"><Info size={18} /><strong>{markedToday.other}</strong><span>Absent, late or leave</span></div>
        <div className="scan-stat"><QrCode size={18} /><strong>{log.filter((row) => row.tone === 'ok').length}</strong><span>Scanned in this session</span></div>
      </div>

      <div className="scan-grid">
        <div className="panel scan-log-panel">
          <div className="panel-header">
            <div>
              <span className="eyebrow">This session</span>
              <h2>Scanned cards</h2>
            </div>
            {busy && <span className="register-status"><Loader2 size={14} className="auth-spinner" /> Reading…</span>}
          </div>

          {log.length === 0 ? (
            <div className="empty-state large">
              <ScanLine size={20} /> Nothing scanned yet. Press Start scanning and hold a card in front of the camera.
            </div>
          ) : (
            <ul className="scan-log">
              {log.map((row) => (
                <li key={row.key} className={`scan-log-row ${row.tone}`}>
                  <span className="scan-log-icon">
                    {row.tone === 'ok' ? <CheckCircle2 size={16} /> : row.tone === 'info' ? <Info size={16} /> : <XCircle size={16} />}
                  </span>
                  <span className="scan-log-copy">
                    <strong>{row.title}</strong>
                    <small>{row.detail}</small>
                  </span>
                  <time>{row.at}</time>
                </li>
              ))}
            </ul>
          )}

          <div className="scan-manual">
            <label className="control-field">
              <span className="scan-manual-label"><Keyboard size={14} /> No camera? Type or paste the code</span>
              <div className="scan-manual-row">
                <input
                  value={manual}
                  onChange={(event) => setManual(event.target.value)}
                  onKeyDown={(event) => { if (event.key === 'Enter') { event.preventDefault(); void submitManual(); } }}
                  placeholder="SD1|S|…"
                  spellCheck={false}
                />
                <button type="button" className="secondary-button" onClick={() => void submitManual()} disabled={!manual.trim() || busy}>
                  Mark
                </button>
              </div>
            </label>
          </div>
        </div>

        <div className="panel scan-roster-panel">
          <div className="panel-header">
            <div>
              <span className="eyebrow">Already on record</span>
              <h2>Register for {date}</h2>
            </div>
            <span className="result-count">{markedToday.total} marked</span>
          </div>
          {markedToday.total === 0 ? (
            <div className="empty-state large">No student has been marked for this date yet.</div>
          ) : (
            <ul className="scan-roster">
              {students
                .filter((student) => storedMarks.has(student.id))
                .sort((a, b) => a.class_name.localeCompare(b.class_name) || a.full_name.localeCompare(b.full_name))
                .map((student) => (
                  <li key={student.id}>
                    <span className={`scan-dot ${storedMarks.get(student.id)}`} />
                    <span className="scan-roster-copy">
                      <strong>{student.full_name}</strong>
                      <small>{student.class_name} · {student.section_name} · {student.admission_number}</small>
                    </span>
                    <span className={`scan-status ${storedMarks.get(student.id)}`}>{storedMarks.get(student.id)}</span>
                  </li>
                ))}
            </ul>
          )}
          <p className="scan-note">
            <AlertCircle size={14} />
            An approved leave, a half day or a recorded absence is never overwritten by a scan.
          </p>
        </div>
      </div>

      {scanning && (
        <QrScannerModal
          title="Scan a student ID card"
          hint={`Marking present for ${date}. Hold the card steady inside the square.`}
          onCode={handleCode}
          onClose={() => setScanning(false)}
        />
      )}
    </div>
  );
}
