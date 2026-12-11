import { useCallback, useEffect, useMemo, useState } from 'react';
import { CircleAlert as AlertCircle, Briefcase, CalendarDays, Clock, CreditCard, FileText, Megaphone, MessageSquare, CalendarOff } from 'lucide-react';
import { useAuth } from '@/lib/auth';
import {
  fetchAnnouncements,
  fetchEvents,
  fetchJobApplications,
  fetchVisitingCards,
  type Announcement,
  type JobApplication,
  type SchoolEvent,
  type VisitingCard,
} from '@/lib/utilityTools';
import { UtilityVisitingCardsTab } from '@/components/UtilityVisitingCardsTab';
import { UtilityJobApplicationsTab } from '@/components/UtilityJobApplicationsTab';
import { UtilityEventsTab } from '@/components/UtilityEventsTab';
import { UtilitySmsTemplatesTab } from '@/components/UtilitySmsTemplatesTab';
import type { Student } from '@/lib/schoolTypes';
import { UtilityAnnouncementsTab } from '@/components/UtilityAnnouncementsTab';
import { UtilityTimetableTab } from '@/components/UtilityTimetableTab';
import { UtilityHolidaysTab } from '@/components/UtilityHolidaysTab';
import { UtilityReportsTab } from '@/components/UtilityReportsTab';

type UtilityTab = 'cards' | 'jobs' | 'events' | 'sms' | 'announcements' | 'timetable' | 'holidays' | 'reports';

// The three everyday tools a teacher may open. Everything else on this screen belongs to the
// school office, and the tabs are hidden from the teacher rather than merely disabled.
const TEACHER_TABS: UtilityTab[] = ['events', 'timetable', 'holidays'];

const TABS: { id: UtilityTab; label: string; hint: string; icon: typeof CreditCard }[] = [
  { id: 'cards', label: 'Visiting Cards', hint: 'Print cards for staff and visitors', icon: CreditCard },
  { id: 'jobs', label: 'Job Applications', hint: 'Track applications received', icon: Briefcase },
  { id: 'events', label: 'Events', hint: 'School events and functions', icon: CalendarDays },
  { id: 'sms', label: 'SMS Templates', hint: 'Message wording for notices', icon: MessageSquare },
  { id: 'announcements', label: 'Announcements', hint: 'School-wide notices', icon: Megaphone },
  { id: 'timetable', label: 'Timetable', hint: 'Class schedules by day', icon: Clock },
  { id: 'holidays', label: 'Holidays', hint: 'Closed days from the calendar', icon: CalendarOff },
  { id: 'reports', label: 'Reports', hint: 'Summary across all tools', icon: FileText },
];

export function UtilityToolsModule({ onToast, students, onOpenTemplates }: { onToast: (message: string) => void; students?: Student[]; onOpenTemplates?: () => void }) {
  const [tab, setTab] = useState<UtilityTab>('cards');
  const { profile } = useAuth();
  // A teacher keeps only the three read-only tools: the school's events, the class timetable
  // and the holiday calendar. The office tools — visiting cards, job applications, message
  // templates, announcements and the summary reports — are not part of a teacher's work.
  const isTeacher = profile?.role === 'teacher';
  const visibleTabs = useMemo(() => (isTeacher ? TABS.filter((item) => TEACHER_TABS.includes(item.id)) : TABS), [isTeacher]);
  const [cards, setCards] = useState<VisitingCard[]>([]);
  const [jobs, setJobs] = useState<JobApplication[]>([]);
  const [events, setEvents] = useState<SchoolEvent[]>([]);
  const [announcements, setAnnouncements] = useState<Announcement[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');

  const loadRecords = useCallback(async () => {
    setLoading(true);
    const [cardsR, jobsR, eventsR, annR] = await Promise.all([
      fetchVisitingCards(),
      fetchJobApplications(),
      fetchEvents(),
      fetchAnnouncements(),
    ]);
    setCards(cardsR.cards);
    setJobs(jobsR.jobs);
    setEvents(eventsR.events);
    setAnnouncements(annR.announcements);
    setError(cardsR.error ?? jobsR.error ?? eventsR.error ?? annR.error ?? '');
    setLoading(false);
  }, []);

  useEffect(() => { void loadRecords(); }, [loadRecords]);

  const reload = useCallback(async () => { await loadRecords(); }, [loadRecords]);

  const activeTab = useMemo(() => visibleTabs.find((item) => item.id === tab) ?? visibleTabs[0], [visibleTabs, tab]);
  const shownTab: UtilityTab = visibleTabs.some((item) => item.id === tab) ? tab : (visibleTabs[0]?.id ?? 'events');

  return (
    <div className="admin-panel utility-module">
      <div className="admin-header">
        <div>
          <span className="eyebrow">Utility &amp; Tools</span>
          <h2>School Utility Tools</h2>
          <p>{isTeacher
            ? 'The school calendar in one place — events, the class timetable and the holiday list. Read-only; the school office keeps these up to date.'
            : 'Everyday administration tools — visiting cards, job applications, events, announcements, timetables and holidays — all in one place.'}</p>
        </div>
      </div>

      <div className="att-tabs" role="tablist">
        {visibleTabs.map((item) => {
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
              <Icon size={15} />
              <span className="att-tab-label">
                {item.label}
                <small>{item.hint}</small>
              </span>
            </button>
          );
        })}
      </div>

      {error && <div className="fee-alert"><AlertCircle size={16} /><span>{error}</span></div>}

      {shownTab === 'cards' ? (
        <UtilityVisitingCardsTab cards={cards} loading={loading} onReload={reload} onToast={onToast} />
      ) : shownTab === 'jobs' ? (
        <UtilityJobApplicationsTab jobs={jobs} loading={loading} onReload={reload} onToast={onToast} />
      ) : shownTab === 'events' ? (
        <UtilityEventsTab events={events} loading={loading} onReload={reload} onToast={onToast} />
      ) : shownTab === 'sms' ? (
        <UtilitySmsTemplatesTab onToast={onToast} students={students} onOpenTemplates={onOpenTemplates} />
      ) : shownTab === 'announcements' ? (
        <UtilityAnnouncementsTab announcements={announcements} loading={loading} onReload={reload} onToast={onToast} />
      ) : shownTab === 'timetable' ? (
        <UtilityTimetableTab onToast={onToast} />
      ) : shownTab === 'holidays' ? (
        <UtilityHolidaysTab onToast={onToast} />
      ) : (
        <UtilityReportsTab onToast={onToast} />
      )}

      <p className="fin-hint no-print">
        <strong>{activeTab.label}</strong> — {activeTab.hint}.
      </p>
    </div>
  );
}
