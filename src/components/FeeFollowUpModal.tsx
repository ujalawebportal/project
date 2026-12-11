import { useEffect, useRef, useState } from 'react';
import {
  Check, ExternalLink, Image as ImageIcon, Loader as Loader2, Lock, Mic, Phone,
  Square, Trash2, Upload, X,
} from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { formatMoney } from '@/lib/fees';
import {
  FOLLOWUP_OUTCOMES, MAX_VOICE_BYTES, logFeeFollowUp, prepareAudio, prepareScreenshot,
  readFileAsDataUrl, type FollowUpOutcome,
} from '@/lib/feeFollowups';
import { whatsappLink } from '@/lib/whatsapp';
import type { Student } from '@/lib/schoolTypes';
import { Money } from '@/components/AmountPrivacy';

type VoiceProof = { url: string; name: string; seconds: number | null };
type ShotProof = { url: string; name: string };

// The "Call & Log Follow-Up" window. The date, the time and the name of the person
// logging the call are shown here but are stamped by the database when the record is
// saved, so what the office sees is a read-only copy of a value it cannot influence.
export function FeeFollowUpModal({ student, whatsappNumber, onClose, onSaved, onToast }: {
  student: Student;
  whatsappNumber: string;
  onClose: () => void;
  onSaved: () => Promise<void> | void;
  onToast: (message: string) => void;
}) {
  const { profile } = useAuth();
  const due = Math.max(0, Number(student.fee_balance ?? 0));

  const [outcome, setOutcome] = useState<FollowUpOutcome>('promised');
  const [promisedDate, setPromisedDate] = useState('');
  const [remarks, setRemarks] = useState('');
  const [voice, setVoice] = useState<VoiceProof | null>(null);
  const [shot, setShot] = useState<ShotProof | null>(null);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [preparing, setPreparing] = useState('');

  const [recording, setRecording] = useState(false);
  const [elapsed, setElapsed] = useState(0);
  const [recError, setRecError] = useState<string | null>(null);

  const recorderRef = useRef<MediaRecorder | null>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const chunksRef = useRef<Blob[]>([]);
  const secondsRef = useRef(0);
  const timerRef = useRef<number | null>(null);
  const audioInput = useRef<HTMLInputElement>(null);
  const shotInput = useRef<HTMLInputElement>(null);

  const [clock, setClock] = useState(() => new Date());
  useEffect(() => {
    const id = window.setInterval(() => setClock(new Date()), 1000);
    return () => window.clearInterval(id);
  }, []);

  const stopTracks = () => {
    if (streamRef.current) {
      streamRef.current.getTracks().forEach((track) => track.stop());
      streamRef.current = null;
    }
    if (timerRef.current) {
      window.clearInterval(timerRef.current);
      timerRef.current = null;
    }
  };

  // Leaving the window while the microphone is live must not leave it recording.
  useEffect(() => () => {
    recorderRef.current?.stop();
    stopTracks();
  }, []);

  const finishRecording = async (mimeType: string) => {
    const seconds = secondsRef.current;
    stopTracks();
    recorderRef.current = null;
    setRecording(false);
    const blob = new Blob(chunksRef.current, { type: mimeType || 'audio/webm' });
    chunksRef.current = [];
    if (blob.size === 0) { setRecError('Nothing was recorded. Please try again.'); return; }
    if (blob.size > MAX_VOICE_BYTES) { setRecError('That recording is over 20 MB. Please record a shorter note.'); return; }
    try {
      setVoice({ url: await readFileAsDataUrl(blob), name: `Voice note recorded at the call (${seconds}s)`, seconds });
    } catch {
      setRecError('The recording could not be prepared. Please try again.');
    }
  };

  const startRecording = async () => {
    setRecError(null);
    if (!navigator.mediaDevices?.getUserMedia || typeof MediaRecorder === 'undefined') {
      setRecError('This browser cannot record audio. Use “Upload a call recording” instead.');
      return;
    }
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      streamRef.current = stream;
      const recorder = new MediaRecorder(stream);
      recorderRef.current = recorder;
      chunksRef.current = [];
      secondsRef.current = 0;
      recorder.ondataavailable = (event) => { if (event.data.size > 0) chunksRef.current.push(event.data); };
      recorder.onstop = () => { void finishRecording(recorder.mimeType); };
      recorder.start();
      setRecording(true);
      setElapsed(0);
      timerRef.current = window.setInterval(() => {
        secondsRef.current += 1;
        setElapsed(secondsRef.current);
      }, 1000);
    } catch {
      stopTracks();
      setRecError('The microphone could not be started. Allow the browser permission and try again.');
    }
  };

  const stopRecording = () => { recorderRef.current?.stop(); };

  const pickAudio = async (file: File | null | undefined) => {
    if (!file) return;
    setError(null);
    setPreparing('audio');
    const result = await prepareAudio(file);
    setPreparing('');
    if (result.error) { setError(result.error); return; }
    setVoice({ url: result.url, name: file.name, seconds: result.seconds });
  };

  const pickShot = async (file: File | null | undefined) => {
    if (!file) return;
    setError(null);
    setPreparing('shot');
    const result = await prepareScreenshot(file);
    setPreparing('');
    if (result.error) { setError(result.error); return; }
    setShot({ url: result.url, name: file.name });
  };

  const submit = async () => {
    setError(null);
    if (remarks.trim().length < 2) { setError('Write a short note about what the parent said.'); return; }
    if (outcome === 'promised' && !promisedDate) { setError('Choose the date the parent promised to pay.'); return; }

    setSaving(true);
    const result = await logFeeFollowUp({
      studentId: student.id,
      outcome,
      promisedDate,
      remarks,
      voiceUrl: voice?.url ?? null,
      voiceName: voice?.name ?? null,
      voiceSeconds: voice?.seconds ?? null,
      screenshotUrl: shot?.url ?? null,
      screenshotName: shot?.name ?? null,
    });
    setSaving(false);
    if (result.error) { setError(result.error); return; }

    onToast('Follow-up logged with the time, your name and the proof attached.');
    await onSaved();
    onClose();
  };

  const dial = student.guardian_phone?.trim();
  const waMessage = `Dear Parent, regarding the outstanding school fee of ${formatMoney(due)} for ${student.full_name} (${student.class_name} · Section ${student.section_name}), please contact the school office. Thank you.`;

  const mmss = `${String(Math.floor(elapsed / 60)).padStart(2, '0')}:${String(elapsed % 60).padStart(2, '0')}`;

  return (
    <div className="notice-overlay" onClick={onClose}>
      <section className="notice-modal fu-modal" onClick={(event) => event.stopPropagation()}>
        <div className="notice-preview-top">
          <div>
            <span className="eyebrow">Call &amp; log follow-up</span>
            <h2 className="fu-modal-title">{student.full_name}</h2>
            <p className="fu-modal-sub">
              {student.class_name} · Section {student.section_name} · {student.admission_number} ·{' '}
              <strong className="fu-due">{<Money value={formatMoney(due)} />}</strong> outstanding
            </p>
          </div>
          <button className="close-button" onClick={onClose} aria-label="Close">×</button>
        </div>

        <div className="fu-locked">
          <Lock size={15} />
          <div>
            <strong>Auto-locked timestamp &amp; logged by</strong>
            <span>
              {clock.toLocaleDateString(undefined, { weekday: 'short', day: '2-digit', month: 'short', year: 'numeric' })}
              {' · '}
              {clock.toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit', second: '2-digit' })}
              {' · '}
              {profile?.full_name ?? 'Signed-in staff'}
            </span>
            <small>The school records the real date and time when you save. Entries cannot be backdated.</small>
          </div>
        </div>

        <div className="fu-dial-row">
          {dial ? (
            <a className="primary-button" href={`tel:${dial}`}><Phone size={15} /> Call {dial}</a>
          ) : (
            <span className="fu-dial-missing"><Phone size={15} /> No phone number saved</span>
          )}
          {whatsappNumber ? (
            <a className="secondary-button" href={whatsappLink(whatsappNumber, waMessage, 'wa.me')} target="_blank" rel="noreferrer">
              <ExternalLink size={15} /> WhatsApp reminder
            </a>
          ) : null}
        </div>

        <div className="fu-form">
          <label className="control-field">
            <span>Call outcome</span>
            <select value={outcome} onChange={(event) => { setOutcome(event.target.value as FollowUpOutcome); if (event.target.value !== 'promised') setPromisedDate(''); }}>
              {FOLLOWUP_OUTCOMES.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}
            </select>
          </label>

          {outcome === 'promised' && (
            <label className="control-field">
              <span>Promised payment date <b className="fu-required">required</b></span>
              <input type="date" value={promisedDate} onChange={(event) => setPromisedDate(event.target.value)} />
            </label>
          )}

          <label className="control-field fu-span">
            <span>Parent response / remarks <b className="fu-required">required</b></span>
            <textarea
              rows={3}
              value={remarks}
              onChange={(event) => setRemarks(event.target.value)}
              placeholder="What did the parent say? e.g. “Father said salary arrives on the 5th and he will clear the balance.”"
              maxLength={2000}
            />
          </label>
        </div>

        <div className="fu-proof-grid">
          <div className="fu-proof-card">
            <div className="fu-proof-head">
              <Mic size={16} />
              <div><strong>Voice proof</strong><span>Record right after the call, or attach the call recording</span></div>
            </div>

            {voice ? (
              <div className="fu-proof-preview">
                <audio controls src={voice.url} />
                <span className="fu-proof-name">{voice.name}</span>
                <button type="button" className="live-mini danger" onClick={() => setVoice(null)}><Trash2 size={13} /> Remove</button>
              </div>
            ) : (
              <div className="fu-record-row">
                {recording ? (
                  <button type="button" className="fu-record-button recording" onClick={stopRecording}>
                    <Square size={15} /> Stop · <span className="fu-timer">{mmss}</span>
                  </button>
                ) : (
                  <button type="button" className="fu-record-button" onClick={() => void startRecording()}>
                    <Mic size={15} /> Record voice note
                  </button>
                )}
                <button type="button" className="secondary-button" onClick={() => audioInput.current?.click()} disabled={preparing === 'audio'}>
                  {preparing === 'audio' ? <Loader2 size={15} className="auth-spinner" /> : <Upload size={15} />} Upload audio file
                </button>
              </div>
            )}

            {recording && <p className="fu-rec-hint">Recording… speak your summary of the call, then press Stop.</p>}
            {recError && <p className="fee-error">{recError}</p>}

            <input ref={audioInput} type="file" accept="audio/*" className="fu-hidden-input" onChange={(event) => void pickAudio(event.target.files?.[0])} />
          </div>

          <div className="fu-proof-card">
            <div className="fu-proof-head">
              <ImageIcon size={16} />
              <div><strong>Proof screenshot</strong><span>Optional — a WhatsApp chat or call-log screenshot</span></div>
            </div>

            {shot ? (
              <div className="fu-proof-preview">
                <button type="button" className="fu-shot-thumb" onClick={() => shotInput.current?.click()}>
                  <img src={shot.url} alt="Proof screenshot" />
                </button>
                <span className="fu-proof-name">{shot.name}</span>
                <button type="button" className="live-mini danger" onClick={() => setShot(null)}><Trash2 size={13} /> Remove</button>
              </div>
            ) : (
              <button type="button" className="fu-shot-drop" onClick={() => shotInput.current?.click()} disabled={preparing === 'shot'}>
                {preparing === 'shot' ? <Loader2 size={20} className="auth-spinner" /> : <ImageIcon size={20} />}
                <span>Attach a screenshot</span>
                <small>PNG or JPEG, up to 12 MB</small>
              </button>
            )}

            <input ref={shotInput} type="file" accept="image/*" className="fu-hidden-input" onChange={(event) => void pickShot(event.target.files?.[0])} />
          </div>
        </div>

        {error && <p className="fee-error">{error}</p>}

        <div className="notice-preview-actions">
          <button className="secondary-button" onClick={onClose} disabled={saving}>Cancel</button>
          <button className="primary-button" onClick={() => void submit()} disabled={saving || recording}>
            {saving ? <Loader2 size={16} className="auth-spinner" /> : <Check size={16} />} Save follow-up log
          </button>
        </div>
      </section>
    </div>
  );
}

// A tiny shared overlay for viewing a proof screenshot full size.
export function ProofImageViewer({ url, name, onClose }: { url: string; name: string; onClose: () => void }) {
  return (
    <div className="fu-image-overlay" onClick={onClose}>
      <div className="fu-image-frame" onClick={(event) => event.stopPropagation()}>
        <div className="fu-image-top">
          <span>{name}</span>
          <button className="close-button" onClick={onClose} aria-label="Close"><X size={16} /></button>
        </div>
        <img src={url} alt={name} />
      </div>
    </div>
  );
}
