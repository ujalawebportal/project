import { useEffect, useMemo, useState } from 'react';
import { CalendarDays, CalendarOff, Clock, Megaphone, Sparkles } from 'lucide-react';
import { formatDisplayDate } from '@/lib/classOffDays';
import { CALENDAR_DAY_LABELS, WEEKDAY_LABELS, type CalendarDayType } from '@/lib/attendance';
import { formatDayRange } from '@/lib/attendance';
import { fetchPortalUtility, type PortalUtilityPayload } from '@/lib/portalData';

type Tab = 'timetable' | 'events' | 'holidays' | 'announcements';

const TABS: { id: Tab; label: string; icon: typeof Clock }[] = [
  { id: 'timetable', label: 'Timetable', icon: Clock },
  { id: 'events', label: 'Events', icon: CalendarDays },
  { id: 'holidays', label: 'Holidays', icon: CalendarOff },
  { id: 'announcements', label: 'Announcements', icon: Megaphone },
];

// The school's timetable, events, holidays and notices as the family sees them: read-only
// throughout, and the timetable is narrowed to the child's own class and section by the
// database function behind it.
export function PortalUtilityPanel({ className, sectionName }: { className: string; sectionName: string }) {
  const [payload, setPayload] = useState<PortalUtilityPayload | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [tab, setTab] = useState<Tab>('timetable');

  useEffect(() => {
    let active = true;
    setLoading(true);
    void (async () => {
      const result = await fetchPortalUtility(className, sectionName);
      if (!active) return;
      setPayload(result.payload);
      setError(result.error);
      setLoading(false);
    })();
    return () => { active = false; };
  }, [className, sectionName]);

  const byDay = useMemo(() => {
    const grouped = new Map<number, PortalUtilityPayload['timetable']>();
    for (const entry of payload?.timetable ?? []) {
      if (!grouped.has(entry.day_of_week)) grouped.set(entry.day_of_week, []);
      grouped.get(entry.day_of_week)!.push(entry);
    }
    for (const list of grouped.values()) list.sort((a, b) => a.period - b.period);
    return grouped;
  }, [payload]);

  const activeDays = useMemo(
    () => Array.from(byDay.keys()).sort((a, b) => a - b),
    [byDay],
  );

  const today = new Date().toISOString().slice(0, 10);

  return (
    <section className="panel">
      <div className="panel-header">
        <div>
          <span className="eyebrow">Utility</span>
          <h2>Class timetable, events &amp; notices</h2>
          <p className="panel-subtitle">
            The school calendar for {className} · Section {sectionName}. Everything here is read-only.
          </p>
        </div>
        <Sparkles size={20} />
      </div>

      <div className="att-tabs" role="tablist">
        {TABS.map((item) => {
          const Icon = item.icon;
          return (
            <button
              key={item.id}
              type="button"
              role="tab"
              aria-selected={tab === item.id}
              className={`att-tab ${tab === item.id ? 'active' : ''}`}
              onClick={() => setTab(item.id)}
            >
              <Icon size={15} /> {item.label}
            </button>
          );
        })}
      </div>

      {error && <p className="dmc-warning">{error}</p>}

      {loading ? (
        <p className="empty-state">Loading the school calendar…</p>
      ) : tab === 'timetable' ? (
        activeDays.length === 0 ? (
          <p className="empty-state">No timetable has been published for {className} · Section {sectionName} yet.</p>
        ) : (
          <div className="util-tt-grid">
            {activeDays.map((day) => (
              <div className="util-tt-day" key={day}>
                <div className="util-tt-day-head">
                  <Clock size={14} />
                  <strong>{WEEKDAY_LABELS[day]}</strong>
                  <span className="fee-mono">{byDay.get(day)!.length} period{byDay.get(day)!.length !== 1 ? 's' : ''}</span>
                </div>
                <div className="util-tt-periods">
                  {byDay.get(day)!.map((entry) => (
                    <div className="util-tt-period" key={entry.id}>
                      <div className="util-tt-period-info">
                        <span className="util-tt-num">P{entry.period}</span>
                        <div>
                          <strong>{entry.subject || '—'}</strong>
                          <small>
                            {entry.teacher_name || '—'}
                            {entry.start_time ? ` · ${entry.start_time}${entry.end_time ? `–${entry.end_time}` : ''}` : ''}
                            {entry.room ? ` · ${entry.room}` : ''}
                          </small>
                        </div>
                      </div>
                    </div>
                  ))}
                </div>
              </div>
            ))}
          </div>
        )
      ) : tab === 'events' ? (
        (payload?.events ?? []).length === 0 ? (
          <p className="empty-state">No school event has been listed yet.</p>
        ) : (
          <ul className="portal-card-list">
            {(payload?.events ?? []).map((event) => (
              <li key={event.id} className="portal-card">
                <div className="portal-card-head">
                  <strong>{event.title}</strong>
                  <span className={`fee-status ${event.status === 'completed' ? 'paid' : event.status === 'cancelled' ? 'unpaid' : 'partial'}`}>
                    {event.status || 'upcoming'}
                  </span>
                </div>
                <div className="portal-card-meta">
                  <span><CalendarDays size={13} /> {formatDisplayDate(event.event_date)}{event.end_date && event.end_date !== event.event_date ? ` → ${formatDisplayDate(event.end_date)}` : ''}</span>
                  {event.location && <span>{event.location}</span>}
                </div>
                {event.description && <p>{event.description}</p>}
              </li>
            ))}
          </ul>
        )
      ) : tab === 'holidays' ? (
        (payload?.holidays ?? []).length === 0 ? (
          <p className="empty-state">No holiday has been added to the school calendar yet.</p>
        ) : (
          <div className="table-wrap">
            <table>
              <thead>
                <tr><th>Title</th><th>Type</th><th>Dates</th><th>Notes</th></tr>
              </thead>
              <tbody>
                {(payload?.holidays ?? []).map((holiday) => (
                  <tr key={holiday.id} className={(holiday.end_date || holiday.day_date) < today ? 'holiday-past' : ''}>
                    <td><strong>{holiday.title}</strong></td>
                    <td><span className="fee-status neutral">{CALENDAR_DAY_LABELS[holiday.day_type as CalendarDayType] ?? holiday.day_type}</span></td>
                    <td className="fee-mono">{formatDayRange(holiday.day_date, holiday.end_date)}</td>
                    <td>{holiday.notes || '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )
      ) : (payload?.announcements ?? []).length === 0 ? (
        <p className="empty-state">No announcement has been posted yet.</p>
      ) : (
        <ul className="portal-card-list">
          {(payload?.announcements ?? []).map((notice) => (
            <li key={notice.id} className="portal-card">
              <div className="portal-card-head">
                <strong>{notice.title}</strong>
                {notice.priority && notice.priority !== 'normal' && (
                  <span className={`fee-status ${notice.priority === 'high' || notice.priority === 'urgent' ? 'unpaid' : 'partial'}`}>
                    {notice.priority}
                  </span>
                )}
              </div>
              {notice.start_date && <div className="portal-card-meta"><span><CalendarDays size={13} /> {formatDisplayDate(notice.start_date)}</span></div>}
              <p>{notice.body}</p>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
