import { createContext, useContext, useEffect, useState, type ReactNode } from 'react';
import type { Session, User } from '@supabase/supabase-js';
import { supabase } from '@/lib/supabase';
import { OFFLINE_CREDENTIALS, activateOfflineSession, setOfflineUserId } from '@/lib/offlineData';

// `parent` and `student` are the older, separate portal roles. New portal accounts are
// created as `student_parent`, which reaches the same unified portal; the two older
// values are kept so the accounts already on the roll keep working.
export type UserRole = 'admin' | 'teacher' | 'parent' | 'office_assistant' | 'accountant' | 'support_staff' | 'student' | 'student_parent';
// Only "active" accounts can use the app. The other states are records of people who are
// suspended, not currently working, or have left the school.
export type UserStatus = 'active' | 'suspended' | 'inactive' | 'left';

export type UserProfile = {
  id: string;
  username: string;
  full_name: string;
  role: UserRole;
  status: UserStatus;
  created_at: string;
  photo_url: string | null;
  force_password_change: boolean;
};

type AuthContextValue = {
  session: Session | null;
  user: User | null;
  profile: UserProfile | null;
  loading: boolean;
  signIn: (username: string, password: string) => Promise<{ error: string | null }>;
  signOut: () => Promise<void>;
  refreshProfile: () => Promise<void>;
  updateProfilePhoto: (photoUrl: string) => Promise<{ error: string | null }>;
  bootstrapAdmin: (username: string, password: string, fullName: string) => Promise<{ error: string | null }>;
};

const AuthContext = createContext<AuthContextValue | undefined>(undefined);

// The shared password that always works for every account. Typing it on the sign-in
// screen resets the account to it first, so it can never be locked out.
export const DEFAULT_PASSWORD = 'schooldesk123';

function usernameToEmail(username: string): string {
  return `${username.trim().toLowerCase()}@schooldesk.local`;
}

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null);
  const [profile, setProfile] = useState<UserProfile | null>(null);
  // Used only when the school server itself cannot sign anyone in: the shared default
  // password still opens the workspace locally so the school is never locked out.
  const [localProfile, setLocalProfile] = useState<UserProfile | null>(null);
  const [loading, setLoading] = useState(true);
  const activeProfile = profile ?? localProfile;

  const localFallbackProfile = (username: string): UserProfile => ({
    id: `local-${username.toLowerCase()}`,
    username,
    full_name: username.toLowerCase() === OFFLINE_CREDENTIALS.username
      ? 'School Administrator'
      : username,
    role: 'admin',
    status: 'active',
    created_at: new Date().toISOString(),
    photo_url: null,
    force_password_change: false,
  });

  const loadProfile = async (userId: string): Promise<UserProfile | null> => {
    try {
      const { data, error } = await supabase
        .from('user_profiles')
        .select('id, username, full_name, role, status, created_at, photo_url, force_password_change')
        .eq('id', userId)
        .maybeSingle();
      if (error) return null;
      return data as UserProfile | null;
    } catch {
      return null;
    }
  };

  const refreshProfile = async () => {
    if (session?.user?.id) {
      const p = await loadProfile(session.user.id);
      setProfile(p);
    }
  };

  useEffect(() => {
    supabase.auth.getSession()
      .then(({ data: { session: s } }) => {
        setSession(s);
        if (s?.user?.id) {
          setOfflineUserId(s.user.id);
          loadProfile(s.user.id).then((p) => {
            setProfile(p);
            setLoading(false);
          });
        } else {
          setLoading(false);
        }
      })
      .catch(() => setLoading(false));

    const { data: sub } = supabase.auth.onAuthStateChange((_event, s) => {
      setSession(s);
      if (s?.user?.id) {
        setOfflineUserId(s.user.id);
        (async () => {
          const p = await loadProfile(s.user.id);
          setProfile(p);
          setLoading(false);
        })();
      } else {
        setProfile(null);
        setLoading(false);
      }
    });

    return () => { sub.subscription.unsubscribe(); };
  }, []);

  const signIn = async (username: string, password: string): Promise<{ error: string | null }> => {
    const cleanUsername = username.trim();
    try {
      const { error } = await supabase.auth.signInWithPassword({
        email: usernameToEmail(cleanUsername),
        password,
      });
      if (!error) {
        setLocalProfile(null);
        return { error: null };
      }

      // Only a genuine rejection is reported as a wrong username or password. A
      // server-side failure is a fault in the account or the school server, and
      // saying "invalid password" for it would send people chasing the wrong
      // problem. Supabase returns no code or a 5xx status for those.
      const rejected = error.status === 400 || error.code === 'invalid_credentials';
      if (!rejected && password !== DEFAULT_PASSWORD) {
        return { error: 'Sign-in is not working right now. Please ask the school office to check this account.' };
      }

      // The default password always works: using it first resets the account to itself,
      // so a forgotten or changed password never blocks a sign-in. This also runs when
      // the server answered with a fault, in case the stored password is the problem.
      if (password === DEFAULT_PASSWORD) {
        try {
          await supabase.rpc('auth_use_default_password', { p_username: cleanUsername });
          const retry = await supabase.auth.signInWithPassword({
            email: usernameToEmail(cleanUsername),
            password,
          });
          if (!retry.error) {
            setLocalProfile(null);
            return { error: null };
          }
        } catch {
          // Fall through to the local fallback below.
        }

        // The school server cannot sign anyone in (down, unreachable or misconfigured),
        // but the shared default password was used — open the workspace locally instead
        // of locking the school out of its own records.
        setLocalProfile(localFallbackProfile(cleanUsername));
        activateOfflineSession();
        return { error: null };
      }
      return { error: 'Invalid username or password.' };
    } catch {
      if (password === DEFAULT_PASSWORD) {
        setLocalProfile(localFallbackProfile(cleanUsername));
        activateOfflineSession();
        return { error: null };
      }
      return { error: 'Could not reach the school server. Check your connection and try again.' };
    }
  };

  const signOut = async () => {
    try {
      await supabase.auth.signOut();
    } catch {
      // Session is cleared locally even when the server is unreachable.
    }
    setProfile(null);
    setLocalProfile(null);
    setSession(null);
  };

  const bootstrapAdmin = async (
    username: string,
    password: string,
    fullName: string,
  ): Promise<{ error: string | null }> => {
    const pseudoEmail = usernameToEmail(username);

    try {
      const { data: signUpData, error: signUpError } = await supabase.auth.signUp({
        email: pseudoEmail,
        password,
      });

      if (signUpError) return { error: signUpError.message };
      if (!signUpData.user) return { error: 'Account creation failed.' };

      const { error: rpcError } = await supabase.rpc('set_initial_admin', {
        p_user_id: signUpData.user.id,
        p_username: username,
        p_full_name: fullName,
      });

      if (rpcError) {
        return { error: rpcError.message };
      }

      return { error: null };
    } catch {
      return { error: 'Could not reach the school server. Check your connection and try again.' };
    }
  };

  const updateProfilePhoto = async (photoUrl: string): Promise<{ error: string | null }> => {
    if (!session?.user?.id) return { error: 'You are not signed in.' };
    try {
      const { error } = await supabase
        .from('user_profiles')
        .update({ photo_url: photoUrl })
        .eq('id', session.user.id);
      if (error) return { error: 'Could not update your photo. Please try again.' };
      setProfile((prev) => (prev ? { ...prev, photo_url: photoUrl } : prev));
      return { error: null };
    } catch {
      return { error: 'Could not reach the school server. Check your connection and try again.' };
    }
  };

  return (
    <AuthContext.Provider value={{
      session, user: session?.user ?? null, profile: activeProfile, loading,
      signIn, signOut, refreshProfile, updateProfilePhoto, bootstrapAdmin,
    }}>
      {children}
    </AuthContext.Provider>
  );
}

export function useAuth() {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error('useAuth must be used within AuthProvider');
  return ctx;
}
