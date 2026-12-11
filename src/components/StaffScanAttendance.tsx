import { useCallback, useEffect, useRef, useState } from 'react';
import { AlertCircle, CheckCircle2, Keyboard, QrCode, ScanLine, Usb, XCircle } from 'lucide-react';
import { QrScannerModal } from '@/components/QrScannerModal';
import { parseQrValue } from '@/lib/qrPayload';
import { scanStaffCheckIn, type StaffScanResult } from '@/lib/staffQrAttendance';
import { todayKey } from '@/lib/attendance';
import { fetchStaffAttendance } from '@/lib/staffAttendance';

type LogEntry = {
  id: string;
  name: string;
  role: string;
  action: string;
  status: string;
  time: string;
  tone: 'ok' | 'info' | 'error';
  message: string;
};

const ROLE_LABELS: Record<string, string> = {
  admin: 'Administrator',
  teacher: 'Teacher',
  office_assistant: 'Office Assistant',
  accountant: 'Accountant',
  support_staff: 'Support Staff',
};

function playBeep(ok: boolean) {
  try {
    const ctx = new (window.AudioContext || (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext)();
    const osc = ctx.createOscillator();
    const gain = ctx.createGain();
    osc.connect(gain);
    gain.connect(ctx.destination);
    osc.frequency.value = ok ? 880 : 220;
    gain.gain.setValueAtTime(0.15, ctx.currentTime);
    gain.gain.exponentialRampToValueAtTime(0.001, ctx.currentTime + 0.2);
    osc.start(ctx.currentTime);
    osc.stop(ctx.currentTime + 0.2);
    void ctx.close();
  } catch { /* audio not available */ }
}

export function StaffScanAttendance({ onToast }: { onToast: (message: string) => void }) {
  const [cameraOpen, setCameraOpen] = useState(false);
  const [manualCode, setManualCode] = useState('');
  const [log, setLog] = useState<LogEntry[]>([]);
  const [todaySummary, setTodaySummary] = useState<{ checkedIn: number; checkedOut: number; present: number; late: number }>({ checkedIn: 0, checkedOut: 0, present: 0, late: 0 });
  const busyRef = useRef(false);
  const [date] = useState(() => todayKey());

  const refreshSummary = useCallback(async () => {
    const rows = await fetchStaffAttendance(date);
    setTodaySummary({
      checkedIn: rows.filter((r) => r.check_in_at !== null).length,
      checkedOut: rows.filter((r) => r.check_out_at !== null).length,
      present: rows.filter((r) => r.status === 'present').length,
      late: rows.filter((r) => r.status === 'late').length,
    });
  }, [date]);

  useEffect(() => { void refreshSummary(); }, [refreshSummary]);

  const handleCode = useCallback(async (code: string) => {
    if (busyRef.current) return;
    busyRef.current = true;
    try {
      const parsed = parseQrValue(code);
      if (parsed && parsed.kind !== 'staff') {
        playBeep(false);
        const entry: LogEntry = {
          id: crypto.randomUUID(),
          name: '—',
          role: '—',
          action: 'rejected',
          status: '—',
          time: new Date().toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit' }),
          tone: 'error',
          message: 'This is a student or gate pass code, not a staff code.',
        };
        setLog((prev) => [entry, ...prev].slice(0, 40));
        return;
      }

      const result: StaffScanResult = await scanStaffCheckIn(code);
      playBeep(result.ok);
      if (!result.ok && result.action === null) onToast(result.message);

      const tone: LogEntry['tone'] = result.ok ? (result.action === 'already_done' ? 'info' : 'ok') : 'error';
      const entry: LogEntry = {
        id: crypto.randomUUID(),
        name: result.staffName ?? 'Unknown',
        role: ROLE_LABELS[result.staffRole ?? ''] ?? result.staffRole ?? '—',
        action: result.action ?? 'error',
        status: result.status ?? '—',
        time: new Date().toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit' }),
        tone,
        message: result.message,
      };
      setLog((prev) => [entry, ...prev].slice(0, 40));
      void refreshSummary();
    } finally {
      busyRef.current = false;
    }
  }, [refreshSummary]);

  const submitManual = (event: React.FormEvent) => {
    event.preventDefault();
    const code = manualCode.trim();
    if (!code) return;
    void handleCode(code);
    setManualCode('');
  };

  return (
    <div className="scan-attendance">
      <div className="scan-grid">
        <div className="scan-hero">
          <div className="scan-hero-top">
            <span className="eyebrow"><ScanLine size={14} /> Staff check-in / check-out</span>
            <h2>Scan a staff QR code</h2>
            <p>
              The first scan of the day records the check-in time and marks the staff member
              Present or Late based on the school's opening time. A second scan records the
              check-out time.
            </p>
          </div>
          <div className="scan-hero-actions">
            <button type="button" className="primary-button" onClick={() => setCameraOpen(true)}>
              <QrCode size={16} /> Open camera scanner
            </button>
          </div>

          <div className="scan-stats">
            <div className="scan-stat"><CheckCircle2 size={16} /><strong>{todaySummary.checkedIn}</strong><span>Checked in</span></div>
            <div className="scan-stat"><strong>{todaySummary.checkedOut}</strong><span>Checked out</span></div>
            <div className="scan-stat"><strong>{todaySummary.present}</strong><span>Present</span></div>
            <div className="scan-stat"><strong>{todaySummary.late}</strong><span>Late</span></div>
          </div>
        </div>

        <div className="scan-usb-panel">
          <span className="eyebrow"><Usb size={14} /> USB / keyboard scanner</span>
          <p>Plug in a USB barcode scanner, click the box below, and scan a card. The scanner types the code and presses Enter — no camera needed.</p>
          <form onSubmit={submitManual} className="scan-usb-form">
            <Keyboard size={16} />
            <input
              autoFocus
              value={manualCode}
              onChange={(event) => setManualCode(event.target.value)}
              placeholder="Scan or paste a staff code here…"
              className="scan-usb-input"
            />
            <button type="submit" className="secondary-button">Submit</button>
          </form>
        </div>
      </div>

      <div className="scan-log-section">
        <h3>Today's scan log</h3>
        {log.length === 0 ? (
          <div className="empty-state">No scans yet. Open the camera or use a USB scanner to check staff in.</div>
        ) : (
          <ul className="scan-log">
            {log.map((entry) => (
              <li key={entry.id} className={`scan-log-item scan-tone-${entry.tone}`}>
                <span className="scan-log-icon">
                  {entry.tone === 'ok' ? <CheckCircle2 size={16} /> : entry.tone === 'error' ? <XCircle size={16} /> : <AlertCircle size={16} />}
                </span>
                <span className="scan-log-name">
                  <strong>{entry.name}</strong>
                  <small>{entry.role}</small>
                </span>
                <span className="scan-log-detail">{entry.message}</span>
                <span className="scan-log-time">{entry.time}</span>
              </li>
            ))}
          </ul>
        )}
      </div>

      {cameraOpen && (
        <QrScannerModal
          title="Scan staff QR code"
          hint="Point the camera at the QR code on the staff ID card. The first scan checks in; a second scan checks out."
          onCode={handleCode}
          onClose={() => setCameraOpen(false)}
        />
      )}
    </div>
  );
}
