import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  BadgeCheck, CalendarClock, Check, Clock, DoorOpen, FileBadge2, Images, Loader as Loader2,
  Percent, RefreshCw, Undo2, UserRoundX, Video, X,
} from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { formatMoney } from '@/lib/fees';
import { logAuditEvent } from '@/lib/auditLog';
import {
  confirmWithdrawal,
  decideCertificate,
  decideConcession,
  decideGalleryItem,
  decideGatePass,
  decideLiveClass,
  decideMeeting,
  fetchPendingApprovals,
  type PendingApprovals,
  type PendingApprovalCounts,
} from '@/lib/pendingApprovals';

const formatMeetingDay = (value: string | null) => {
  if (!value) return '—';
  const parsed = new Date(`${value.slice(0, 10)}T00:00:00`);
  return Number.isNaN(parsed.getTime()) ? value : parsed.toLocaleDateString(undefined, { day: '2-digit', month: 'short', year: 'numeric' });
};

type QueueKey = 'concessions' | 'gate_passes' | 'live_classes' | 'gallery' | 'withdrawals' | 'certificates' | 'meetings';

const QUEUES: { key: QueueKey; label: string; icon: typeof Clock; blurb: string; module: string }[] = [
  { key: 'concessions', label: 'Fee concessions', icon: Percent, blurb: 'Scholarship, orphan and staff-child discounts waiting for sign-off.', module: 'fees' },
  { key: 'gate_passes', label: 'Half-day gate passes', icon: DoorOpen, blurb: 'Early-leave requests raised by the accounts office.', module: 'halfday' },
  { key: 'live_classes', label: 'Live classes', icon: Video, blurb: 'Online classes a teacher has scheduled after school.', module: 'liveclasses' },
  { key: 'gallery', label: 'Media approvals', icon: Images, blurb: 'Photos and videos shared for a student or a class.', module: 'gallery' },
  { key: 'withdrawals', label: 'Withdrawals & SLC', icon: UserRoundX, blurb: 'Leaving records and school leaving certificates already issued.', module: 'withdrawals' },
  { key: 'certificates', label: 'Issue certificates', icon: FileBadge2, blurb: 'Certificates prepared but not yet released to the family.', module: 'certificates' },
  { key: 'meetings', label: 'Staff meetings', icon: CalendarClock, blurb: 'Meetings the office assistant scheduled, waiting for your go-ahead.', module: 'staffmeetings' },
];

const formatWhen = (value: string | null) => {
  if (!value) return '—';
  const parsed = new Date(value);
  return Number.isNaN(parsed.getTime()) ? '—' : parsed.toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });
};

const formatDay = (value: string | null) => {
  if (!value) return '—';
  const parsed = new Date(`${value.slice(0, 10)}T00:00:00`);
  return Number.isNaN(parsed.getTime()) ? value : parsed.toLocaleDateString(undefined, { day: '2-digit', month: 'short', year: 'numeric' });
};

// The class a record belongs to, written the way the roster shows it.
const classLine = (className: string | null | undefined, sectionName: string | null | undefined) =>
  [className, sectionName].filter(Boolean).join(' · ') || '—';

type RejectTarget = {
  queue: QueueKey;
  id: string;
  label: string;
  // A concession is turned down with a reason the family can read, so the reason is
  // required there. Everywhere else it is a note for the file.
  requiresReason: boolean;
  // Shown when a decline cannot simply be stored as "rejected".
  warning?: string;
};

export function ApprovalCenter({ onToast, onOpenModule }: { onToast: (message: string) => void; onOpenModule: (view: string) => void }) {
  const { profile } = useAuth();
  const approverName = profile?.full_name ?? 'Administrator';
  const [data, setData] = useState<PendingApprovals | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [queue, setQueue] = useState<QueueKey>('concessions');
  const [busyId, setBusyId] = useState('');
  const [rejecting, setRejecting] = useState<RejectTarget | null>(null);
  const [reason, setReason] = useState('');
  const [confirming, setConfirming] = useState<{ id: string; label: string; note: string } | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    const result = await fetchPendingApprovals();
    setData(result.data);
    setError(result.error);
    setLoading(false);
  }, []);

  useEffect(() => { void load(); }, [load]);

  const counts: PendingApprovalCounts = useMemo(
    () => data?.counts ?? { concessions: 0, gate_passes: 0, live_classes: 0, gallery: 0, withdrawals: 0, certificates: 0, meetings: 0, total: 0 },
    [data],
  );
  const rows = data?.[queue] ?? [];
  const activeQueue = QUEUES.find((item) => item.key === queue)!;

  // The queue the administrator is looking at is moved to the first one that still has
  // something in it after a decision empties it, so the screen never sits on a blank tab.
  const advanceIfEmpty = useCallback((resolved: QueueKey) => {
    setData((current) => {
      if (!current) return current;
      const next = { ...current, [resolved]: [] } as PendingApprovals;
      next.counts = { ...current.counts, [resolved]: 0 };
      next.total = Math.max(0, current.total - 1);
      return next;
    });
    if (rows.length <= 1) {
      const nextQueue = QUEUES.find((item) => item.key !== resolved && counts[item.key] > 0);
      if (nextQueue) setQueue(nextQueue.key);
    }
  }, [rows.length, counts]);

  const runApprove = async (target: { queue: QueueKey; id: string; label: string; studentId?: string | null }) => {
    setBusyId(target.id);
    try {
      if (target.queue === 'concessions') {
        const result = await decideConcession(target.id, 'approved', approverName);
        if (result.error) { onToast(result.error); return; }
        await logAuditEvent({ action: 'concession_approved', category: 'approvals', entityType: 'student', entityId: target.id, entityLabel: target.label, studentId: target.id, details: { approved_by: approverName } });
        onToast(`Approved concession for ${target.label}.`);
      } else if (target.queue === 'gate_passes') {
        const result = await decideGatePass(target.id, 'approved');
        if (result.error) { onToast(result.error); return; }
        await logAuditEvent({ action: 'gate_pass_approved', category: 'approvals', entityType: 'half_day_leave', entityId: target.id, entityLabel: target.label, studentId: target.studentId ?? null, details: { approved_by: approverName } });
        onToast(`Gate pass released for ${target.label}.`);
      } else if (target.queue === 'live_classes') {
        const result = await decideLiveClass(target.id, 'approved');
        if (result.error) { onToast(result.error); return; }
        await logAuditEvent({ action: 'live_class_approved', category: 'approvals', entityType: 'live_class', entityId: target.id, entityLabel: target.label, details: { approved_by: approverName, parent_notices: result.parentNotices } });
        onToast(`Live class for ${target.label} is approved.`);
      } else if (target.queue === 'gallery') {
        const result = await decideGalleryItem(target.id, 'approved');
        if (result.error) { onToast(result.error); return; }
        await logAuditEvent({ action: 'media_approved', category: 'approvals', entityType: 'gallery_media', entityId: target.id, entityLabel: target.label, studentId: target.studentId ?? null, details: { approved_by: approverName, parent_notices: result.parentNotices } });
        onToast(`Media published for ${target.label}.`);
      } else if (target.queue === 'certificates') {
        const result = await decideCertificate(target.id, 'approved');
        if (result.error) { onToast(result.error); return; }
        await logAuditEvent({ action: 'certificate_released', category: 'approvals', entityType: 'student_certificate', entityId: target.id, entityLabel: target.label, studentId: target.studentId ?? null, details: { approved_by: approverName } });
        onToast(`Certificate for ${target.label} is released to the family.`);
      } else if (target.queue === 'meetings') {
        const result = await decideMeeting(target.id, 'approved');
        if (result.error) { onToast(result.error); return; }
        await logAuditEvent({ action: 'staff_meeting_approved', category: 'approvals', entityType: 'staff_meeting', entityId: target.id, entityLabel: target.label, details: { approved_by: approverName } });
        onToast(`Meeting "${target.label}" is approved and visible to staff.`);
      } else {
        // Withdrawal: the database writes the entry itself, so nothing is logged here.
        const result = await confirmWithdrawal(target.id, '');
        if (result.error) { onToast(result.error); return; }
        onToast(result.message ?? 'Leaving record confirmed.');
      }
      advanceIfEmpty(target.queue);
      await load();
    } finally {
      setBusyId('');
    }
  };

  const submitRejection = async () => {
    if (!rejecting) return;
    const note = reason.trim();
    if (rejecting.requiresReason && !note) { onToast('Please enter a reason so the family understands the decision.'); return; }
    setBusyId(rejecting.id);
    try {
      if (rejecting.queue === 'concessions') {
        const result = await decideConcession(rejecting.id, 'rejected', approverName, note);
        if (result.error) { onToast(result.error); return; }
        await logAuditEvent({ action: 'concession_rejected', category: 'approvals', entityType: 'student', entityId: rejecting.id, entityLabel: rejecting.label, studentId: rejecting.id, details: { rejected_by: approverName, reason: note } });
        onToast(`Rejected concession for ${rejecting.label}.`);
      } else if (rejecting.queue === 'live_classes') {
        const result = await decideLiveClass(rejecting.id, 'rejected', note);
        if (result.error) { onToast(result.error); return; }
        await logAuditEvent({ action: 'live_class_rejected', category: 'approvals', entityType: 'live_class', entityId: rejecting.id, entityLabel: rejecting.label, details: { rejected_by: approverName, reason: note } });
        onToast(`Live class for ${rejecting.label} was declined.`);
      } else if (rejecting.queue === 'gallery') {
        const result = await decideGalleryItem(rejecting.id, 'rejected');
        if (result.error) { onToast(result.error); return; }
        await logAuditEvent({ action: 'media_rejected', category: 'approvals', entityType: 'gallery_media', entityId: rejecting.id, entityLabel: rejecting.label, details: { rejected_by: approverName, reason: note } });
        onToast(`Media for ${rejecting.label} was declined.`);
      } else if (rejecting.queue === 'meetings') {
        const result = await decideMeeting(rejecting.id, 'rejected');
        if (result.error) { onToast(result.error); return; }
        await logAuditEvent({ action: 'staff_meeting_rejected', category: 'approvals', entityType: 'staff_meeting', entityId: rejecting.id, entityLabel: rejecting.label, details: { rejected_by: approverName, reason: note } });
        onToast(`Meeting "${rejecting.label}" was declined.`);
      } else {
        const result = rejecting.queue === 'gate_passes'
          ? await decideGatePass(rejecting.id, 'rejected')
          : await decideCertificate(rejecting.id, 'rejected');
        if (result.error) { onToast(result.error); return; }
        onToast(rejecting.queue === 'gate_passes' ? 'The gate pass request was withdrawn.' : 'The certificate was withdrawn.');
      }
      setRejecting(null);
      setReason('');
      advanceIfEmpty(rejecting.queue);
      await load();
    } finally {
      setBusyId('');
    }
  };

  const submitRestore = async () => {
    if (!confirming) return;
    setBusyId(confirming.id);
    try {
      const result = await confirmWithdrawal(confirming.id, confirming.note.trim() || 'Sent back to the active roll.');
      if (result.error) { onToast(result.error); return; }
      await logAuditEvent({ action: 'withdrawal_sent_back', category: 'approvals', entityType: 'student', entityId: confirming.id, entityLabel: confirming.label, studentId: confirming.id, details: { note: confirming.note.trim() || null } });
      onToast(`${confirming.label} is back on the active roll.`);
      setConfirming(null);
      advanceIfEmpty('withdrawals');
      await load();
    } finally {
      setBusyId('');
    }
  };

  const pendingLabel = useMemo(() => (counts.total === 0 ? 'Nothing is waiting for a decision' : `${counts.total} item${counts.total === 1 ? '' : 's'} waiting for a decision`), [counts.total]);

  return (
    <div className="admin-panel approval-center">
      <div className="admin-header">
        <div>
          <span className="eyebrow">Principal&rsquo;s desk</span>
          <h2>Pending approvals</h2>
          <p>Every decision the school is waiting on, in one list. Approve or decline here and the module behind it is updated straight away — the discount is applied, the media is published, the certificate is released.</p>
        </div>
        <div className="admin-header-actions">
          <button className="secondary-button" onClick={() => void load()} disabled={loading}>
            {loading ? <Loader2 size={16} className="spin" /> : <RefreshCw size={16} />} Refresh
          </button>
          <button className="secondary-button" onClick={() => onOpenModule(activeQueue.module)}>
            Open {activeQueue.label}
          </button>
        </div>
      </div>

      <div className="approval-summary" role="tablist" aria-label="Approval queues">
        {QUEUES.map((item) => {
          const Icon = item.icon;
          const value = counts[item.key];
          return (
            <button
              key={item.key}
              type="button"
              role="tab"
              aria-selected={queue === item.key}
              className={`approval-tile${queue === item.key ? ' is-active' : ''}${value > 0 ? ' has-work' : ''}`}
              onClick={() => setQueue(item.key)}
            >
              <span className="approval-tile-icon"><Icon size={17} /></span>
              <span className="approval-tile-body">
                <strong>{value}</strong>
                <small>{item.label}</small>
              </span>
            </button>
          );
        })}
      </div>

      {error ? <div className="approval-banner error">{error}</div> : null}

      <section className="panel approval-panel">
        <div className="approval-panel-head">
          <div>
            <span className="eyebrow"><Clock size={13} /> {pendingLabel}</span>
            <h2>{activeQueue.label}</h2>
            <p>{activeQueue.blurb}</p>
          </div>
          {counts.total === 0 && !loading ? <span className="approval-all-clear"><BadgeCheck size={16} /> All clear</span> : null}
        </div>

        {loading && !data ? (
          <div className="empty-state large"><Loader2 size={18} className="spin" /> Loading approvals…</div>
        ) : rows.length === 0 ? (
          <div className="empty-state large">Nothing is waiting here. Choose another queue above.</div>
        ) : (
          <div className="approval-list">
            {queue === 'concessions' && data?.concessions.map((item) => (
              <ApprovalRow
                key={item.id}
                title={item.student_name}
                subtitle={`${classLine(item.class_name, item.section_name)} · Adm ${item.admission_number ?? '—'}`}
                meta={`${item.category ?? 'Concession'}${item.fee_concession_percentage ? ` · ${item.fee_concession_percentage}%` : ''}${item.fee_concession_amount ? ` · ${formatMoney(item.fee_concession_amount)}` : ''}`}
                foot={`Outstanding balance ${formatMoney(item.fee_balance ?? 0)} · raised ${formatWhen(item.requested_at)}`}
                busy={busyId === item.id}
                onApprove={() => void runApprove({ queue: 'concessions', id: item.id, label: item.student_name })}
                onReject={() => { setRejecting({ queue: 'concessions', id: item.id, label: item.student_name, requiresReason: true }); setReason(''); }}
              />
            ))}

            {queue === 'gate_passes' && data?.gate_passes.map((item) => (
              <ApprovalRow
                key={item.id}
                title={item.student_name ?? 'Student'}
                subtitle={`${classLine(item.class_name, item.section_name)} · Pass ${item.gate_pass_id ?? '—'}`}
                meta={`Leaving ${formatDay(item.leave_date)} at ${item.exit_time ?? '—'} · ${item.request_mode ?? 'In person'}`}
                foot={`${item.reason ?? 'No reason given'} · raised ${formatWhen(item.requested_at)}`}
                busy={busyId === item.id}
                onApprove={() => void runApprove({ queue: 'gate_passes', id: item.id, label: item.student_name ?? 'student', studentId: item.student_id })}
                onReject={() => { setRejecting({ queue: 'gate_passes', id: item.id, label: item.student_name ?? 'this student', requiresReason: false, warning: 'The request will be removed from the desk. A gate pass that has already been released cannot be declined, so this only works while it is still waiting.' }); setReason(''); }}
              />
            ))}

            {queue === 'live_classes' && data?.live_classes.map((item) => (
              <ApprovalRow
                key={item.id}
                title={item.lesson_topic}
                subtitle={`${classLine(item.class_name, item.section_name)} · ${item.subject_name}`}
                meta={`${item.teacher_name} · ${formatDay(item.class_date)} at ${item.start_time ?? '—'} · ${item.duration_minutes ?? 0} mins`}
                foot={`${item.mode === 'audio' ? 'Audio only' : 'Audio and video'} · raised ${formatWhen(item.requested_at)}`}
                busy={busyId === item.id}
                onApprove={() => void runApprove({ queue: 'live_classes', id: item.id, label: `${item.class_name}-${item.section_name}` })}
                onReject={() => { setRejecting({ queue: 'live_classes', id: item.id, label: item.lesson_topic, requiresReason: true }); setReason(''); }}
              />
            ))}

            {queue === 'gallery' && data?.gallery.map((item) => (
              <ApprovalRow
                key={item.id}
                title={item.title}
                subtitle={item.target_type === 'student' ? `For ${item.student_name ?? 'a student'} · ${classLine(item.class_name, item.section_name)}` : `For class ${classLine(item.class_name, item.section_name)}`}
                meta={`${item.media_type === 'video' ? 'Video' : 'Photo'} · shared by ${item.uploader_name ?? 'a member of staff'}`}
                foot={`Raised ${formatWhen(item.requested_at)}`}
                busy={busyId === item.id}
                onApprove={() => void runApprove({ queue: 'gallery', id: item.id, label: item.title, studentId: item.student_id })}
                onReject={() => { setRejecting({ queue: 'gallery', id: item.id, label: item.title, requiresReason: true }); setReason(''); }}
              />
            ))}

            {queue === 'withdrawals' && data?.withdrawals.map((item) => (
              <ApprovalRow
                key={item.id}
                title={item.student_name}
                subtitle={`${classLine(item.class_name, item.section_name)} · Adm ${item.admission_number ?? '—'}`}
                meta={`${item.leaving_status ?? 'Inactive'} · left ${formatDay(item.leaving_date)}`}
                foot={`SLC ${item.slc_serial_number ?? '—'} · certificate ${item.leaving_certificate_number ?? '—'} · balance ${formatMoney(item.fee_balance ?? 0)}`}
                busy={busyId === item.id}
                approveLabel="Confirm reviewed"
                rejectLabel="Send back to roll"
                onApprove={() => void runApprove({ queue: 'withdrawals', id: item.id, label: item.student_name })}
                onReject={() => setConfirming({ id: item.id, label: item.student_name, note: '' })}
              />
            ))}

            {queue === 'certificates' && data?.certificates.map((item) => (
              <ApprovalRow
                key={item.id}
                title={`${item.title ?? item.certificate_type.replace(/_/g, ' ')} — ${item.student_name ?? 'Student'}`}
                subtitle={`${classLine(item.class_name, item.section_name)} · ${item.certificate_number ?? '—'}`}
                meta={`Prepared by ${item.issued_by ?? 'the office'} · ${formatDay(item.issued_on)}`}
                foot={`Raised ${formatWhen(item.requested_at)}`}
                busy={busyId === item.id}
                approveLabel="Release to family"
                onApprove={() => void runApprove({ queue: 'certificates', id: item.id, label: item.student_name ?? 'this student', studentId: item.student_id })}
                onReject={() => { setRejecting({ queue: 'certificates', id: item.id, label: item.student_name ?? 'this certificate', requiresReason: false, warning: 'The certificate will be removed from the register. A certificate that has already been released to the family cannot be withdrawn, so this only works while it is still on hold.' }); setReason(''); }}
              />
            ))}
            {queue === 'meetings' && data?.meetings.map((item) => (
              <ApprovalRow
                key={item.id}
                title={item.title}
                subtitle={`Scheduled by ${item.created_by_name || 'the office'} · ${item.mode === 'online' ? 'Online' : 'In-Person'}`}
                meta={`${formatMeetingDay(item.meeting_date)} at ${item.start_time}`}
                foot={`Raised ${formatWhen(item.requested_at)} · staff will see it only after you approve`}
                busy={busyId === item.id}
                onApprove={() => void runApprove({ queue: 'meetings', id: item.id, label: item.title })}
                onReject={() => { setRejecting({ queue: 'meetings', id: item.id, label: item.title, requiresReason: false, warning: 'The meeting will be marked declined and removed from the staff list. The office assistant can schedule it again.' }); setReason(''); }}
              />
            ))}
          </div>
        )}
      </section>

      {rejecting && (
        <div className="notice-overlay" onClick={() => setRejecting(null)}>
          <section className="notice-modal" onClick={(event) => event.stopPropagation()}>
            <div className="notice-preview-top">
              <span className="eyebrow">Decline</span>
              <button className="close-button" onClick={() => setRejecting(null)} aria-label="Close"><X size={18} /></button>
            </div>
            <h2 className="mt-3 text-lg font-bold text-slate-800">Decline for {rejecting.label}</h2>
            {rejecting.warning ? <p className="approval-warning">{rejecting.warning}</p> : null}
            <label className="control-field mt-3">
              {rejecting.requiresReason ? 'Reason (shown on the record)' : 'Note for the file (optional)'}
              <textarea
                autoFocus
                rows={3}
                value={reason}
                onChange={(event) => setReason(event.target.value)}
                placeholder={rejecting.requiresReason ? 'e.g. Income evidence does not qualify for this scholarship bracket.' : 'e.g. Request withdrawn by the family.'}
              />
            </label>
            <div className="notice-preview-actions">
              <button className="secondary-button" onClick={() => setRejecting(null)}>Cancel</button>
              <button
                className="primary-button danger"
                disabled={busyId === rejecting.id || (rejecting.requiresReason && !reason.trim())}
                onClick={() => void submitRejection()}
              >
                {busyId === rejecting.id ? 'Saving…' : 'Confirm decline'}
              </button>
            </div>
          </section>
        </div>
      )}

      {confirming && (
        <div className="notice-overlay" onClick={() => setConfirming(null)}>
          <section className="notice-modal" onClick={(event) => event.stopPropagation()}>
            <div className="notice-preview-top">
              <span className="eyebrow"><Undo2 size={14} /> Send back to the roll</span>
              <button className="close-button" onClick={() => setConfirming(null)} aria-label="Close"><X size={18} /></button>
            </div>
            <h2 className="mt-3 text-lg font-bold text-slate-800">Bring {confirming.label} back?</h2>
            <p className="approval-warning">
              Their leaving record and the school leaving certificate details already saved on the record will be cleared, and the student returns to the active class lists. The SLC number already printed on the family&rsquo;s papers cannot be recalled — issue a fresh certificate if the withdrawal goes ahead again.
            </p>
            <label className="control-field mt-3">
              Note for the file (optional)
              <textarea autoFocus rows={2} value={confirming.note} onChange={(event) => setConfirming({ ...confirming, note: event.target.value })} placeholder="e.g. Withdrawal was entered in error." />
            </label>
            <div className="notice-preview-actions">
              <button className="secondary-button" onClick={() => setConfirming(null)}>Cancel</button>
              <button className="primary-button danger" disabled={busyId === confirming.id} onClick={() => void submitRestore()}>
                {busyId === confirming.id ? 'Saving…' : 'Send back to active roll'}
              </button>
            </div>
          </section>
        </div>
      )}
    </div>
  );
}

function ApprovalRow({ title, subtitle, meta, foot, busy, approveLabel = 'Approve', rejectLabel = 'Decline', onApprove, onReject }: {
  title: string;
  subtitle: string;
  meta: string;
  foot: string;
  busy: boolean;
  approveLabel?: string;
  rejectLabel?: string;
  onApprove: () => void;
  onReject: () => void;
}) {
  return (
    <article className="approval-row">
      <div className="approval-row-main">
        <strong>{title}</strong>
        <span className="approval-row-sub">{subtitle}</span>
        <span className="approval-row-meta">{meta}</span>
        <small className="approval-row-foot">{foot}</small>
      </div>
      <div className="approval-row-actions">
        <button className="primary-button" disabled={busy} onClick={onApprove}>
          {busy ? <Loader2 size={15} className="spin" /> : <Check size={15} />} {approveLabel}
        </button>
        <button className="secondary-button" disabled={busy} onClick={onReject}>
          {rejectLabel === 'Send back to roll' ? <Undo2 size={15} /> : <X size={15} />} {rejectLabel}
        </button>
      </div>
    </article>
  );
}
