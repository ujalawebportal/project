import { useCallback, useState } from 'react';
import { BadgeCheck, Keyboard, Loader as Loader2, ScanLine, ShieldAlert, ShieldCheck, XCircle } from 'lucide-react';
import { QrScannerModal } from '@/components/QrScannerModal';
import { lookupGatePass, type GatePassCheck } from '@/lib/qrAttendance';
import { parseQrValue } from '@/lib/qrPayload';

type State =
  | { kind: 'idle' }
  | { kind: 'busy' }
  | { kind: 'error'; message: string }
  | { kind: 'found'; pass: GatePassCheck };

const formatDateTime = (value: string | null): string => {
  if (!value) return '—';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return value;
  return date.toLocaleString(undefined, { day: 'numeric', month: 'long', year: 'numeric', hour: 'numeric', minute: '2-digit' });
};

// The check the guard at the gate needs: hold the slip's QR in front of the camera and
// the school's own record is shown back. A slip that was never approved, or one whose
// code belongs to no pass at all, is reported as not valid rather than left ambiguous.
export function GatePassVerifyPanel({ onToast }: { onToast: (message: string) => void }) {
  const [scanning, setScanning] = useState(false);
  const [state, setState] = useState<State>({ kind: 'idle' });
  const [manual, setManual] = useState('');

  const check = useCallback(async (text: string) => {
    const payload = parseQrValue(text);
    if (!payload) {
      setState({ kind: 'error', message: 'That code was not issued by this school.' });
      return;
    }
    if (payload.kind === 'student') {
      setState({ kind: 'error', message: 'That is a student ID card, not a gate pass.' });
      return;
    }

    setState({ kind: 'busy' });
    const result = await lookupGatePass(text);
    if (!result.ok) {
      setState({ kind: 'error', message: result.message });
      return;
    }
    setState({ kind: 'found', pass: result });
    if (!result.verified) onToast(`Gate pass ${result.gatePassId} is still waiting to be released.`);
  }, [onToast]);

  const submitManual = async () => {
    const value = manual.trim();
    if (!value) return;
    setManual('');
    await check(value);
  };

  return (
    <div className="gp-verify">
      <div className="panel gp-verify-head">
        <div>
          <span className="eyebrow">Gate check</span>
          <h2>Verify a gate pass</h2>
          <p>
            Scan the QR code printed on a half-day gate pass to confirm it on the school record before
            releasing a student. Only a pass that has been released shows as valid.
          </p>
        </div>
        <div className="gp-verify-actions">
          <button type="button" className="primary-button" onClick={() => setScanning(true)}>
            <ScanLine size={17} /> Scan a gate pass
          </button>
        </div>
      </div>

      {state.kind === 'idle' && (
        <div className="panel">
          <div className="empty-state large">
            <ShieldCheck size={24} />
            <p>No pass checked yet.</p>
            <span>Scan a slip, or type its code below if the camera is not available.</span>
          </div>
        </div>
      )}

      {state.kind === 'busy' && (
        <div className="panel">
          <div className="empty-state large"><Loader2 size={22} className="auth-spinner" /> <p>Checking the school record…</p></div>
        </div>
      )}

      {state.kind === 'error' && (
        <div className="gp-verify-result invalid">
          <div className="gp-verify-banner">
            <XCircle size={22} />
            <strong>Not a valid gate pass</strong>
          </div>
          <p className="scan-note" style={{ marginTop: 0 }}>{state.message}</p>
        </div>
      )}

      {state.kind === 'found' && (
        <div className={`gp-verify-result ${state.pass.verified ? 'valid' : 'invalid'}`}>
          <div className="gp-verify-banner">
            {state.pass.verified ? <BadgeCheck size={22} /> : <ShieldAlert size={22} />}
            <strong>
              {state.pass.verified
                ? `Verified — gate pass ${state.pass.gatePassId}`
                : `Not released — gate pass ${state.pass.gatePassId}`}
            </strong>
          </div>
          <div className="gp-verify-rows">
            <div><span>Student</span><strong>{state.pass.studentName ?? '—'}</strong></div>
            <div><span>Class</span><strong>{state.pass.className ?? '—'} · Section {state.pass.sectionName ?? '—'}</strong></div>
            <div><span>Roll number</span><strong>{state.pass.rollNumber ?? '—'}</strong></div>
            <div><span>Exit time</span><strong>{formatDateTime(state.pass.exitTime)}</strong></div>
            <div><span>Receiver</span><strong>{state.pass.receiverName ?? '—'}</strong></div>
            <div><span>Receiver CNIC</span><strong>{state.pass.receiverCnic ?? '—'}</strong></div>
            <div><span>Reason</span><strong>{state.pass.reason ?? '—'}</strong></div>
            <div><span>Released by</span><strong>{state.pass.approvedBy ?? '—'}</strong></div>
          </div>
          <button type="button" className="secondary-button gp-verify-close" onClick={() => setState({ kind: 'idle' })}>
            Check another pass
          </button>
        </div>
      )}

      <div className="panel">
        <label className="control-field">
          <span className="scan-manual-label"><Keyboard size={14} /> Or type the code printed on the slip</span>
          <div className="gp-verify-manual">
            <input
              value={manual}
              onChange={(event) => setManual(event.target.value)}
              onKeyDown={(event) => { if (event.key === 'Enter') { event.preventDefault(); void submitManual(); } }}
              placeholder="SD1|G|…"
              spellCheck={false}
            />
            <button type="button" className="secondary-button" onClick={() => void submitManual()} disabled={!manual.trim()}>
              Check
            </button>
          </div>
        </label>
      </div>

      {scanning && (
        <QrScannerModal
          title="Scan a gate pass"
          hint="Hold the QR code printed on the slip inside the square."
          onCode={check}
          onClose={() => setScanning(false)}
        />
      )}
    </div>
  );
}
