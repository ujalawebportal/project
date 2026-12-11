import { createContext, useContext, useEffect, useState, type ReactNode } from 'react';
import { fetchSessions, saveSession, type AcademicSession } from '@/lib/systemSetup';

type SessionContextValue = {
  sessions: AcademicSession[];
  currentSession: AcademicSession | null;
  selectedSession: AcademicSession | null;
  selectedSessionId: string | null;
  loading: boolean;
  selectSession: (id: string) => void;
  addSession: (draft: { session_name: string; start_date: string | null; end_date: string | null }) => Promise<string | null>;
  refresh: () => Promise<void>;
};

const SessionContext = createContext<SessionContextValue | undefined>(undefined);

const STORAGE_KEY = 'schooldesk_selected_session';

export function SessionProvider({ children }: { children: ReactNode }) {
  const [sessions, setSessions] = useState<AcademicSession[]>([]);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);

  const load = async () => {
    const { sessions: list } = await fetchSessions();
    setSessions(list);
    if (list.length > 0) {
      const current = list.find((s) => s.is_current) ?? list[0];
      const stored = localStorage.getItem(STORAGE_KEY);
      const match = stored ? list.find((s) => s.id === stored) : null;
      setSelectedId(match?.id ?? current.id);
    }
    setLoading(false);
  };

  useEffect(() => { void load(); }, []);

  const selectSession = (id: string) => {
    setSelectedId(id);
    localStorage.setItem(STORAGE_KEY, id);
  };

  const addSession = async (draft: { session_name: string; start_date: string | null; end_date: string | null }): Promise<string | null> => {
    const error = await saveSession({ ...draft, is_current: false });
    if (error) return error;
    await load();
    return null;
  };

  const currentSession = sessions.find((s) => s.is_current) ?? null;
  const selectedSession = sessions.find((s) => s.id === selectedId) ?? null;

  return (
    <SessionContext.Provider value={{
      sessions,
      currentSession,
      selectedSession,
      selectedSessionId: selectedId,
      loading,
      selectSession,
      addSession,
      refresh: load,
    }}>
      {children}
    </SessionContext.Provider>
  );
}

export function useSession(): SessionContextValue {
  const ctx = useContext(SessionContext);
  if (!ctx) throw new Error('useSession must be used within SessionProvider');
  return ctx;
}
