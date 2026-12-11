import { useEffect, useState } from 'react';
import { CalendarCheck, CalendarClock, CalendarX, Check, Clock, Loader as Loader2, MapPin, MessageSquareWarning, Pencil, Send, Shirt, Trash2, X } from 'lucide-react';
import { useAuth } from '@/lib/auth';
import {
  APPOINTMENT_STATUS_LABELS,
  DAYS_OF_WEEK,
  MEET_WITH_LABELS,
  confirmAppointment,
  createAppointment,
  deleteAppointment,
  fetchAllAppointments,
  fetchAvailability,
  fetchMyAppointments,
  fetchTeacherAppointments,
  updateAppointmentStatus,
  upsertAvailability,
  type Appointment,
  type AppointmentStatus,
  type Availability,
  type MeetWith,
} from '@/lib/appointments';
import {
  CATEGORY_LABELS,
  sendParentMessage,
  type ParentMessageCategory,
} from '@/lib/parentInbox';
import { whatsappLink } from '@/lib/whatsapp';

const TIME_SLOTS = [
  '08:00 AM', '09:00 AM', '10:00 AM', '11:00 AM',
  '12:00 PM', '01:00 PM', '02:00 PM', '03:00 PM',
];

function availabilityText(av: Availability | null): string {
  if (!av) return '';
  const days = av.available_days.length > 0 ? av.available_days.join(', ') : 'Any day';
  if (av.start_time && av.end_time) return `${days} · ${av.start_time} – ${av.end_time}`;
  return days;
}

export function PortalQuickActions({
  studentId,
  studentName,
  onToast,
}: {
  studentId: string | null;
  studentName: string;
  onToast: (message: string) => void;
}) {
  const { profile } = useAuth();
  const [showAppointment, setShowAppointment] = useState(false);
  const [showComplaint, setShowComplaint] = useState(false);
  const [myAppointments, setMyAppointments] = useState<Appointment[]>([]);

  const refreshAppointments = async () => {
    if (!profile?.id) return;
    const { appointments } = await fetchMyAppointments(profile.id);
    setMyAppointments(appointments);
  };

  useEffect(() => {
    void refreshAppointments();
  }, [profile?.id]);

  const pendingCount = myAppointments.filter((a) => a.status === 'pending').length;

  return (
    <>
      <div className="portal-quick-actions">
        <button
          type="button"
          className="neon-pill neon-pill-cyan"
          onClick={() => setShowAppointment(true)}
        >
          <CalendarClock size={20} />
          <span>Book Appointment</span>
          {pendingCount > 0 && <span className="neon-pill-badge">{pendingCount}</span>}
        </button>
        <button
          type="button"
          className="neon-pill neon-pill-magenta"
          onClick={() => setShowComplaint(true)}
        >
          <MessageSquareWarning size={20} />
          <span>Complaint &amp; Suggestions</span>
        </button>
      </div>

      {myAppointments.length > 0 && (
        <div className="portal-appointment-statuses">
          {myAppointments.slice(0, 3).map((apt) => (
            <span key={apt.id} className={`appointment-status-pill appointment-${apt.status}`}>
              <Clock size={13} />
              {MEET_WITH_LABELS[apt.meet_with]}
              {apt.status === 'approved' && apt.confirmed_date
                ? <> · {new Date(apt.confirmed_date).toLocaleDateString(undefined, { dateStyle: 'medium' })} · {apt.confirmed_time}</>
                : <> · {new Date(apt.preferred_date).toLocaleDateString(undefined, { dateStyle: 'medium' })}</>}
              {apt.status === 'approved' && apt.venue && <> · <MapPin size={11} style={{ display: 'inline' }} /> {apt.venue}</>}
              <strong>{APPOINTMENT_STATUS_LABELS[apt.status]}</strong>
            </span>
          ))}
        </div>
      )}

      {showAppointment && (
        <AppointmentModal
          studentId={studentId}
          studentName={studentName}
          requesterName={profile?.full_name ?? ''}
          onClose={() => setShowAppointment(false)}
          onToast={onToast}
          onSubmitted={() => { void refreshAppointments(); }}
        />
      )}

      {showComplaint && (
        <ComplaintModal
          studentId={studentId}
          senderName={profile?.full_name ?? ''}
          onClose={() => setShowComplaint(false)}
          onToast={onToast}
        />
      )}
    </>
  );
}

function AppointmentModal({
  studentId,
  studentName,
  requesterName,
  onClose,
  onToast,
  onSubmitted,
}: {
  studentId: string | null;
  studentName: string;
  requesterName: string;
  onClose: () => void;
  onToast: (message: string) => void;
  onSubmitted: () => void;
}) {
  const [meetWith, setMeetWith] = useState<MeetWith>('principal');
  const [date, setDate] = useState('');
  const [timeSlot, setTimeSlot] = useState('');
  const [reason, setReason] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const [availability, setAvailability] = useState<Availability[]>([]);

  useEffect(() => {
    void (async () => {
      const { availability: av } = await fetchAvailability();
      setAvailability(av);
    })();
  }, []);

  const today = new Date().toISOString().slice(0, 10);
  const relevantAvail = availability.find((a) => a.owner_role === meetWith) ?? null;
  const availText = availabilityText(relevantAvail);

  const handleSubmit = async () => {
    if (!date) { onToast('Please pick a preferred date.'); return; }
    if (!timeSlot) { onToast('Please choose a time slot.'); return; }
    if (!reason.trim()) { onToast('Please write a short reason for the meeting.'); return; }
    setSubmitting(true);
    const { error } = await createAppointment({
      student_id: studentId,
      requester_name: requesterName,
      meet_with: meetWith,
      preferred_date: date,
      preferred_time: timeSlot,
      reason: reason.trim(),
      target_user_id: relevantAvail?.owner_user_id ?? null,
    });
    setSubmitting(false);
    if (error) { onToast(error); return; }
    onToast('Appointment request sent. The school office will confirm it.');
    onSubmitted();
    onClose();
  };

  return (
    <div className="notice-overlay" onClick={onClose}>
      <section className="notice-modal" onClick={(e) => e.stopPropagation()}>
        <div className="notice-preview-top">
          <div>
            <span className="eyebrow"><CalendarClock size={14} /> Book an appointment</span>
            <h2 className="send-notice-heading">Request a meeting</h2>
            <small className="send-notice-sub">For {studentName || 'your child'} — the school office will confirm the time.</small>
          </div>
          <button className="close-button" onClick={onClose} aria-label="Close"><X size={18} /></button>
        </div>

        <div className="notice-modal-body" style={{ display: 'flex', flexDirection: 'column', gap: '14px' }}>
          <div>
            <span className="form-label">Meet with</span>
            <div style={{ display: 'flex', gap: '10px', marginTop: '6px' }}>
              <button
                type="button"
                className={`secondary-button${meetWith === 'principal' ? ' primary-button' : ''}`}
                onClick={() => setMeetWith('principal')}
              >
                Principal
              </button>
              <button
                type="button"
                className={`secondary-button${meetWith === 'class_teacher' ? ' primary-button' : ''}`}
                onClick={() => setMeetWith('class_teacher')}
              >
                Class Teacher
              </button>
            </div>
          </div>

          {availText && (
            <div className="appointment-availability-hint">
              <Clock size={14} />
              <span><strong>{MEET_WITH_LABELS[meetWith]} visiting hours:</strong> {availText}</span>
              {relevantAvail?.note && <em>{relevantAvail.note}</em>}
            </div>
          )}

          <label className="form-field">
            <span className="form-label">Preferred date</span>
            <input
              type="date"
              min={today}
              value={date}
              onChange={(e) => setDate(e.target.value)}
            />
          </label>

          <div>
            <span className="form-label">Time slot</span>
            <div className="appointment-time-grid">
              {TIME_SLOTS.map((slot) => (
                <button
                  key={slot}
                  type="button"
                  className={`time-slot-btn${timeSlot === slot ? ' selected' : ''}`}
                  onClick={() => setTimeSlot(slot)}
                >
                  {slot}
                </button>
              ))}
            </div>
          </div>

          <label className="form-field">
            <span className="form-label">Reason</span>
            <textarea
              value={reason}
              onChange={(e) => setReason(e.target.value)}
              rows={3}
              maxLength={500}
              placeholder="Briefly describe what you'd like to discuss…"
            />
          </label>

          <div className="notice-preview-actions">
            <button type="button" className="secondary-button" onClick={onClose}>Cancel</button>
            <button type="button" className="primary-button" disabled={submitting} onClick={handleSubmit}>
              {submitting ? <Loader2 size={16} className="auth-spinner" /> : <Send size={16} />} {submitting ? 'Sending…' : 'Send request'}
            </button>
          </div>
        </div>
      </section>
    </div>
  );
}

function ComplaintModal({
  studentId,
  senderName,
  onClose,
  onToast,
}: {
  studentId: string | null;
  senderName: string;
  onClose: () => void;
  onToast: (message: string) => void;
}) {
  const [category, setCategory] = useState<ParentMessageCategory>('complaint');
  const [body, setBody] = useState('');
  const [sending, setSending] = useState(false);

  const handleSend = async () => {
    if (!body.trim()) { onToast('Please write your message before sending.'); return; }
    setSending(true);
    const { error } = await sendParentMessage({
      student_id: studentId,
      sender_name: senderName,
      category,
      message_body: body.trim(),
    });
    setSending(false);
    if (error) { onToast(error); return; }
    onToast('Your message has been sent to the Principal.');
    onClose();
  };

  return (
    <div className="notice-overlay" onClick={onClose}>
      <section className="notice-modal" onClick={(e) => e.stopPropagation()}>
        <div className="notice-preview-top">
          <div>
            <span className="eyebrow"><MessageSquareWarning size={14} /> Message to Principal</span>
            <h2 className="send-notice-heading">Complaint &amp; Suggestions</h2>
            <small className="send-notice-sub">Your message goes directly to the school administration. Only the Principal sees it.</small>
          </div>
          <button className="close-button" onClick={onClose} aria-label="Close"><X size={18} /></button>
        </div>

        <div className="notice-modal-body" style={{ display: 'flex', flexDirection: 'column', gap: '14px' }}>
          <label className="form-field">
            <span className="form-label">Category</span>
            <select value={category} onChange={(e) => setCategory(e.target.value as ParentMessageCategory)}>
              <option value="complaint">{CATEGORY_LABELS.complaint}</option>
              <option value="suggestion">{CATEGORY_LABELS.suggestion}</option>
              <option value="leave_request">{CATEGORY_LABELS.leave_request}</option>
            </select>
          </label>

          <label className="form-field">
            <span className="form-label">Your message</span>
            <textarea
              value={body}
              onChange={(e) => setBody(e.target.value)}
              rows={5}
              maxLength={2000}
              placeholder="Write your complaint, suggestion or request here…"
              autoFocus
            />
          </label>

          <div className="notice-preview-actions">
            <button type="button" className="secondary-button" onClick={onClose}>Cancel</button>
            <button type="button" className="primary-button" disabled={sending} onClick={handleSend}>
              {sending ? <Loader2 size={16} className="auth-spinner" /> : <Send size={16} />} {sending ? 'Sending…' : 'Send message'}
            </button>
          </div>
        </div>
      </section>
    </div>
  );
}

// ===== Admin / Teacher appointment management =====

export function AdminAppointmentsPanel({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const [appointments, setAppointments] = useState<Appointment[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [confirmFor, setConfirmFor] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [showAvailability, setShowAvailability] = useState(false);

  const load = async () => {
    setLoading(true);
    const { appointments: appts, error: err } = await fetchAllAppointments();
    setAppointments(appts);
    setError(err);
    setLoading(false);
  };

  useEffect(() => { void load(); }, []);

  const remove = async (id: string) => {
    const { error } = await deleteAppointment(id);
    if (error) { onToast(error); return; }
    onToast('Appointment removed.');
    void load();
  };

  if (loading) return <p className="empty-state">Loading appointment requests…</p>;
  if (error) return <p className="dmc-warning">{error}</p>;

  const pendingCount = appointments.filter((a) => a.status === 'pending').length;

  return (
    <div style={{ padding: '0 20px 20px' }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '12px' }}>
        <p className="panel-subtitle" style={{ margin: 0 }}>
          {pendingCount > 0
            ? `${pendingCount} pending appointment request${pendingCount === 1 ? '' : 's'} from parents.`
            : 'All appointment requests have been reviewed.'}
        </p>
        <button type="button" className="secondary-button" style={{ padding: '6px 12px', fontSize: '0.8125rem' }} onClick={() => setShowAvailability(!showAvailability)}>
          <Clock size={13} /> {showAvailability ? 'Hide' : 'Set'} visiting hours
        </button>
      </div>

      {showAvailability && (
        <AvailabilityEditor onToast={onToast} />
      )}

      {appointments.length === 0 ? (
        <p className="empty-state">No appointment requests from parents yet.</p>
      ) : (
        <div className="recent-list">
          {appointments.map((apt) => (
            <AppointmentRow key={apt.id} apt={apt} onToast={onToast} onReload={load} busy={busy} setBusy={setBusy} confirmFor={confirmFor} setConfirmFor={setConfirmFor} onRemove={remove} canConfirm={profile?.role === 'admin' || profile?.role === 'teacher'} />
          ))}
        </div>
      )}
    </div>
  );
}

function AppointmentRow({
  apt,
  onToast,
  onReload,
  busy,
  setBusy,
  confirmFor,
  setConfirmFor,
  onRemove,
  canConfirm,
}: {
  apt: Appointment;
  onToast: (message: string) => void;
  onReload: () => void;
  busy: boolean;
  setBusy: (v: boolean) => void;
  confirmFor: string | null;
  setConfirmFor: (v: string | null) => void;
  onRemove: (id: string) => void;
  canConfirm: boolean;
}) {
  const [cDate, setCDate] = useState(apt.confirmed_date ?? apt.preferred_date);
  const [cTime, setCTime] = useState(apt.confirmed_time ?? apt.preferred_time);
  const [venue, setVenue] = useState(apt.venue ?? '');
  const [note, setNote] = useState(apt.admin_note ?? '');

  const handleConfirm = async (status: AppointmentStatus) => {
    if (!cDate || !cTime) { onToast('Please set the confirmed date and time.'); return; }
    setBusy(true);
    const { error } = await confirmAppointment(apt.id, status, cDate, cTime, venue.trim() || undefined, note.trim() || undefined);
    setBusy(false);
    if (error) { onToast(error); return; }
    setConfirmFor(null);
    onToast(`Appointment ${status}.`);
    onReload();
  };

  const handleDecline = async () => {
    setBusy(true);
    const { error } = await updateAppointmentStatus(apt.id, 'declined', note.trim() || undefined);
    setBusy(false);
    if (error) { onToast(error); return; }
    setConfirmFor(null);
    onToast('Appointment declined.');
    onReload();
  };

  const waText = apt.status === 'approved' && apt.confirmed_date
    ? `Dear ${apt.requester_name}, your appointment with the ${MEET_WITH_LABELS[apt.meet_with]} has been confirmed for ${new Date(apt.confirmed_date).toLocaleDateString(undefined, { dateStyle: 'long' })} at ${apt.confirmed_time}${apt.venue ? ` at ${apt.venue}` : ''}. — ${'School Office'}`
    : '';

  return (
    <div className="recent-item" style={{ flexDirection: 'column', alignItems: 'stretch', gap: '8px' }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start' }}>
        <div>
          <strong>{apt.requester_name}</strong>
          <span>
            {MEET_WITH_LABELS[apt.meet_with]} · Requested: {new Date(apt.preferred_date).toLocaleDateString(undefined, { dateStyle: 'medium' })} · {apt.preferred_time}
          </span>
        </div>
        <span className={`status-pill appointment-status-${apt.status}`}>
          {APPOINTMENT_STATUS_LABELS[apt.status]}
        </span>
      </div>

      <p style={{ margin: 0, color: 'var(--text-muted)', fontSize: '0.875rem' }}>{apt.reason}</p>

      {apt.status === 'approved' && apt.confirmed_date && (
        <div className="appointment-confirmed-box">
          <CalendarCheck size={15} />
          <div>
            <strong>Confirmed:</strong> {new Date(apt.confirmed_date).toLocaleDateString(undefined, { dateStyle: 'long' })} at {apt.confirmed_time}
            {apt.venue && <> · <MapPin size={12} style={{ display: 'inline' }} /> {apt.venue}</>}
          </div>
          {waText && (
            <a
              className="primary-button"
              style={{ padding: '4px 10px', fontSize: '0.75rem', display: 'inline-flex', alignItems: 'center', gap: '4px', textDecoration: 'none' }}
              href={whatsappLink(undefined, waText, 'wa.me')}
              target="_blank"
              rel="noreferrer"
            >
              <Send size={12} /> WhatsApp Confirmation
            </a>
          )}
        </div>
      )}

      {apt.admin_note && apt.status !== 'approved' && (
        <div style={{ background: 'var(--surface-2)', borderRadius: '8px', padding: '10px 12px' }}>
          <small style={{ color: 'var(--text-muted)', display: 'block', marginBottom: '4px' }}>Note</small>
          <p style={{ margin: 0, fontSize: '0.875rem' }}>{apt.admin_note}</p>
        </div>
      )}

      {apt.status === 'pending' && canConfirm && (
        <>
          {confirmFor === apt.id ? (
            <div className="appointment-confirm-form">
              <span className="form-label">Confirm or adjust the schedule</span>
              <div style={{ display: 'flex', gap: '10px', flexWrap: 'wrap' }}>
                <label className="form-field" style={{ flex: '1 1 140px' }}>
                  <span className="form-label">Confirmed date</span>
                  <input type="date" min={new Date().toISOString().slice(0, 10)} value={cDate} onChange={(e) => setCDate(e.target.value)} />
                </label>
                <label className="form-field" style={{ flex: '1 1 140px' }}>
                  <span className="form-label">Confirmed time</span>
                  <select value={cTime} onChange={(e) => setCTime(e.target.value)}>
                    {TIME_SLOTS.map((s) => <option key={s} value={s}>{s}</option>)}
                  </select>
                </label>
                <label className="form-field" style={{ flex: '1 1 160px' }}>
                  <span className="form-label">Venue / Room</span>
                  <input type="text" value={venue} onChange={(e) => setVenue(e.target.value)} placeholder="e.g. Principal's office" maxLength={200} />
                </label>
              </div>
              <input type="text" value={note} onChange={(e) => setNote(e.target.value)} placeholder="Optional note for the parent…" maxLength={500} style={{ marginTop: '8px' }} />
              <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap', marginTop: '10px' }}>
                <button type="button" className="primary-button" style={{ padding: '6px 12px', fontSize: '0.8125rem' }} disabled={busy} onClick={() => void handleConfirm('approved')}>
                  <Check size={13} /> Confirm Appointment
                </button>
                <button type="button" className="secondary-button" style={{ padding: '6px 12px', fontSize: '0.8125rem', borderColor: '#dc2626', color: '#dc2626' }} disabled={busy} onClick={() => void handleDecline()}>
                  <CalendarX size={13} /> Decline
                </button>
                <button type="button" className="secondary-button" style={{ padding: '6px 12px', fontSize: '0.8125rem' }} onClick={() => setConfirmFor(null)}>
                  Cancel
                </button>
              </div>
            </div>
          ) : (
            <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap', alignItems: 'flex-start' }}>
              <button type="button" className="primary-button" style={{ padding: '6px 12px', fontSize: '0.8125rem' }} onClick={() => { setConfirmFor(apt.id); setCDate(apt.confirmed_date ?? apt.preferred_date); setCTime(apt.confirmed_time ?? apt.preferred_time); setVenue(apt.venue ?? ''); setNote(apt.admin_note ?? ''); }}>
                <Check size={13} /> Confirm appointment
              </button>
              <button type="button" className="secondary-button" style={{ padding: '6px 12px', fontSize: '0.8125rem', borderColor: '#dc2626', color: '#dc2626' }} disabled={busy} onClick={() => void handleDecline()}>
                <CalendarX size={13} /> Decline
              </button>
              <button type="button" className="icon-button" title="Remove" onClick={() => void onRemove(apt.id)}>
                <X size={15} />
              </button>
            </div>
          )}
        </>
      )}

      {apt.status !== 'pending' && (
        <button type="button" className="icon-button" title="Remove" onClick={() => void onRemove(apt.id)}>
          <X size={15} />
        </button>
      )}
    </div>
  );
}

// ===== Availability editor (admin / teacher sets visiting hours) =====

export function AvailabilityEditor({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const [role, setRole] = useState<MeetWith>('principal');
  const [days, setDays] = useState<string[]>(['Mon', 'Tue', 'Wed', 'Thu', 'Fri']);
  const [startTime, setStartTime] = useState('10:00 AM');
  const [endTime, setEndTime] = useState('12:30 PM');
  const [note, setNote] = useState('');
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    if (!profile?.id) return;
    void (async () => {
      const { availability: av } = await fetchAvailability();
      const mine = av.find((a) => a.owner_user_id === profile.id);
      if (mine) {
        setRole(mine.owner_role);
        setDays(mine.available_days);
        setStartTime(mine.start_time);
        setEndTime(mine.end_time);
        setNote(mine.note ?? '');
      }
    })();
  }, [profile?.id]);

  const toggleDay = (d: string) => {
    setDays((prev) => prev.includes(d) ? prev.filter((x) => x !== d) : [...prev, d]);
  };

  const handleSave = async () => {
    setSaving(true);
    const { error } = await upsertAvailability({
      owner_role: role,
      available_days: days,
      start_time: startTime,
      end_time: endTime,
      note: note.trim() || undefined,
    });
    setSaving(false);
    if (error) { onToast(error); return; }
    onToast('Visiting hours saved. Parents will see them when booking.');
  };

  return (
    <div className="availability-editor" style={{ border: '1px solid var(--border)', borderRadius: '12px', padding: '16px', marginBottom: '14px' }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '12px' }}>
        <strong>Set your available days &amp; visiting hours</strong>
        <Clock size={16} style={{ color: 'var(--text-muted)' }} />
      </div>
      <div style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}>
        <label className="form-field" style={{ flex: '1 1 160px' }}>
          <span className="form-label">Role</span>
          <select value={role} onChange={(e) => setRole(e.target.value as MeetWith)}>
            <option value="principal">Principal</option>
            <option value="class_teacher">Class Teacher</option>
          </select>
        </label>
        <div>
          <span className="form-label">Available days</span>
          <div className="availability-days-grid">
            {DAYS_OF_WEEK.map((d) => (
              <button
                key={d}
                type="button"
                className={`day-toggle${days.includes(d) ? ' selected' : ''}`}
                onClick={() => toggleDay(d)}
              >
                {d}
              </button>
            ))}
          </div>
        </div>
        <div style={{ display: 'flex', gap: '10px', flexWrap: 'wrap' }}>
          <label className="form-field" style={{ flex: '1 1 140px' }}>
            <span className="form-label">Visiting hours start</span>
            <select value={startTime} onChange={(e) => setStartTime(e.target.value)}>
              {TIME_SLOTS.map((s) => <option key={s} value={s}>{s}</option>)}
            </select>
          </label>
          <label className="form-field" style={{ flex: '1 1 140px' }}>
            <span className="form-label">Visiting hours end</span>
            <select value={endTime} onChange={(e) => setEndTime(e.target.value)}>
              {TIME_SLOTS.map((s) => <option key={s} value={s}>{s}</option>)}
            </select>
          </label>
        </div>
        <label className="form-field">
          <span className="form-label">Note (optional, shown to parents)</span>
          <input type="text" value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. Please arrive 5 minutes early" maxLength={300} />
        </label>
        <button type="button" className="primary-button" disabled={saving} onClick={() => void handleSave()}>
          {saving ? <Loader2 size={15} className="auth-spinner" /> : <Check size={15} />} Save visiting hours
        </button>
      </div>
    </div>
  );
}

// ===== Teacher appointments panel (for teacher's own portal) =====

export function TeacherAppointmentsPanel({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const [appointments, setAppointments] = useState<Appointment[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [confirmFor, setConfirmFor] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [showAvailability, setShowAvailability] = useState(false);

  const load = async () => {
    if (!profile?.id) return;
    setLoading(true);
    const { appointments: appts, error: err } = await fetchTeacherAppointments(profile.id);
    setAppointments(appts);
    setError(err);
    setLoading(false);
  };

  useEffect(() => { void load(); }, [profile?.id]);

  const remove = async (id: string) => {
    const { error } = await deleteAppointment(id);
    if (error) { onToast(error); return; }
    onToast('Appointment removed.');
    void load();
  };

  if (loading) return <p className="empty-state">Loading appointment requests…</p>;
  if (error) return <p className="dmc-warning">{error}</p>;

  const pendingCount = appointments.filter((a) => a.status === 'pending').length;

  return (
    <div style={{ padding: '0 20px 20px' }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '12px' }}>
        <p className="panel-subtitle" style={{ margin: 0 }}>
          {pendingCount > 0
            ? `${pendingCount} pending appointment request${pendingCount === 1 ? '' : 's'} from parents.`
            : 'No pending appointment requests.'}
        </p>
        <button type="button" className="secondary-button" style={{ padding: '6px 12px', fontSize: '0.8125rem' }} onClick={() => setShowAvailability(!showAvailability)}>
          <Clock size={13} /> {showAvailability ? 'Hide' : 'Set'} visiting hours
        </button>
      </div>

      {showAvailability && <AvailabilityEditor onToast={onToast} />}

      {appointments.length === 0 ? (
        <p className="empty-state">No appointment requests from parents yet.</p>
      ) : (
        <div className="recent-list">
          {appointments.map((apt) => (
            <AppointmentRow key={apt.id} apt={apt} onToast={onToast} onReload={load} busy={busy} setBusy={setBusy} confirmFor={confirmFor} setConfirmFor={setConfirmFor} onRemove={remove} canConfirm={true} />
          ))}
        </div>
      )}
    </div>
  );
}

// ===== Uniform tab component (used inside SchoolBooklistPanel) =====

import {
  deleteUniform,
  fetchUniforms,
  saveUniform,
  uploadUniformImage,
  type UniformEntry,
  type UniformGender,
  type UniformSeason,
  GENDER_LABELS as UNIFORM_GENDER_LABELS,
  SEASON_LABELS as UNIFORM_SEASON_LABELS,
} from '@/lib/uniforms';

const canManageUniform = (role: string | undefined | null): boolean =>
  role === 'admin' || role === 'office_assistant' || role === 'accountant';

export function SchoolUniformTab({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const [uniforms, setUniforms] = useState<UniformEntry[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [editing, setEditing] = useState<{ id: string | null; season: UniformSeason; gender: UniformGender; description: string; imageUrl: string | null } | null>(null);
  const [uploading, setUploading] = useState(false);
  const [busy, setBusy] = useState(false);

  const manageable = canManageUniform(profile?.role);

  const load = async () => {
    setLoading(true);
    const { uniforms: list, error: err } = await fetchUniforms();
    setUniforms(list);
    setError(err);
    setLoading(false);
  };

  useEffect(() => { void load(); }, []);

  const handleFile = async (file: File) => {
    setUploading(true);
    const { url, error: upErr } = await uploadUniformImage(file);
    setUploading(false);
    if (upErr) { onToast(upErr); return; }
    setEditing((prev) => prev ? { ...prev, imageUrl: url } : prev);
    onToast('Image uploaded.');
  };

  const handleSave = async () => {
    if (!editing) return;
    if (!editing.description.trim()) { onToast('Please enter a dress description.'); return; }
    setBusy(true);
    const { error } = await saveUniform({
      id: editing.id || null,
      season: editing.season,
      gender: editing.gender,
      description: editing.description.trim(),
      image_url: editing.imageUrl,
    });
    setBusy(false);
    if (error) { onToast(error); return; }
    onToast(editing.id ? 'Uniform updated.' : 'Uniform added.');
    setEditing(null);
    void load();
  };

  const handleDelete = async (id: string) => {
    setBusy(true);
    const { error } = await deleteUniform(id);
    setBusy(false);
    if (error) { onToast(error); return; }
    onToast('Uniform entry removed.');
    void load();
  };

  if (loading) return <p className="empty-state">Loading uniforms…</p>;

  const seasons: UniformSeason[] = ['summer', 'winter'];
  const genders: UniformGender[] = ['boys', 'girls'];

  return (
    <div style={{ padding: '0 20px 20px' }}>
      {error && <p className="dmc-warning">{error}</p>}

      {manageable && !editing && (
        <button type="button" className="primary-button" style={{ marginBottom: '14px' }} onClick={() => setEditing({ id: null, season: 'summer', gender: 'boys', description: '', imageUrl: null })}>
          <Shirt size={16} /> Add uniform entry
        </button>
      )}

      {editing && (
        <div style={{ border: '1px solid var(--border-color)', borderRadius: '12px', padding: '16px', marginBottom: '14px' }}>
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '12px' }}>
            <strong>{editing.id ? 'Edit uniform entry' : 'Add a new uniform entry'}</strong>
            <button type="button" className="icon-button" onClick={() => setEditing(null)}><X size={16} /></button>
          </div>
          <div style={{ display: 'flex', gap: '12px', flexWrap: 'wrap' }}>
            <label className="form-field" style={{ flex: '1 1 140px' }}>
              <span className="form-label">Season</span>
              <select value={editing.season} onChange={(e) => setEditing({ ...editing, season: e.target.value as UniformSeason })}>
                <option value="summer">{UNIFORM_SEASON_LABELS.summer}</option>
                <option value="winter">{UNIFORM_SEASON_LABELS.winter}</option>
              </select>
            </label>
            <label className="form-field" style={{ flex: '1 1 140px' }}>
              <span className="form-label">Gender</span>
              <select value={editing.gender} onChange={(e) => setEditing({ ...editing, gender: e.target.value as UniformGender })}>
                <option value="boys">{UNIFORM_GENDER_LABELS.boys}</option>
                <option value="girls">{UNIFORM_GENDER_LABELS.girls}</option>
              </select>
            </label>
          </div>
          <label className="form-field" style={{ marginTop: '12px' }}>
            <span className="form-label">Dress description</span>
            <textarea value={editing.description} onChange={(e) => setEditing({ ...editing, description: e.target.value })} rows={3} maxLength={1000} placeholder="e.g. White shirt, navy blue trousers, school tie, black shoes" />
          </label>
          <div style={{ marginTop: '12px' }}>
            <span className="form-label">Uniform photo</span>
            {editing.imageUrl ? (
              <div className="uniform-edit-preview">
                <img src={editing.imageUrl} alt="Uniform preview" />
                <button type="button" className="icon-button" onClick={() => setEditing({ ...editing, imageUrl: null })}><X size={16} /></button>
              </div>
            ) : (
              <input type="file" accept="image/*" disabled={uploading} onChange={(e) => { const f = e.target.files?.[0]; if (f) void handleFile(f); }} />
            )}
            {uploading && <small style={{ color: 'var(--text-muted)' }}>Uploading…</small>}
          </div>
          <div style={{ marginTop: '12px' }}>
            <button type="button" className="primary-button" disabled={busy} onClick={() => void handleSave()}>
              {editing.id ? 'Update' : 'Add'} uniform
            </button>
          </div>
        </div>
      )}

      {uniforms.length === 0 ? (
        <p className="empty-state">No uniform entries yet.{manageable ? ' Click "Add uniform entry" to get started.' : ''}</p>
      ) : (
        <div className="uniform-grid">
          {seasons.map((season) => (
            <div key={season} className="uniform-season-section">
              <h3 className="uniform-season-title">{UNIFORM_SEASON_LABELS[season]}</h3>
              <div className="uniform-cards-row">
                {genders.map((gender) => {
                  const entry = uniforms.find((u) => u.season === season && u.gender === gender);
                  if (!entry) return (
                    <div key={gender} className="uniform-card uniform-card-empty">
                      <Shirt size={32} style={{ color: 'var(--text-muted)' }} />
                      <span>{UNIFORM_GENDER_LABELS[gender]}</span>
                      <small>No entry yet</small>
                    </div>
                  );
                  return (
                    <div key={gender} className="uniform-card">
                      {entry.image_url ? (
                        <img src={entry.image_url} alt={`${UNIFORM_SEASON_LABELS[season]} - ${UNIFORM_GENDER_LABELS[gender]}`} className="uniform-card-img" />
                      ) : (
                        <div className="uniform-card-img-placeholder"><Shirt size={28} /></div>
                      )}
                      <div className="uniform-card-body">
                        <strong>{UNIFORM_GENDER_LABELS[gender]}</strong>
                        <p>{entry.description}</p>
                      </div>
                      {manageable && (
                        <div className="uniform-card-actions">
                          <button type="button" className="icon-button" title="Edit" onClick={() => setEditing({ id: entry.id, season: entry.season, gender: entry.gender, description: entry.description, imageUrl: entry.image_url })}>
                            <Pencil size={14} />
                          </button>
                          <button type="button" className="icon-button" title="Delete" disabled={busy} onClick={() => void handleDelete(entry.id)}>
                            <Trash2 size={14} />
                          </button>
                        </div>
                      )}
                    </div>
                  );
                })}
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

