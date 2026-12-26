'use client';

import React, { createContext, useContext, useEffect, useState, useCallback, useRef } from 'react';
import { AuthSessionDto, Role } from '@kashyap/contracts';
import { purgeBrowserChatOutbox } from '../lib/chat-outbox';
import { ApiClient, SessionRefreshError } from '../lib/api-client';
import { apiFetch, latestToken, rememberToken, renewSession, setRenewer } from '../lib/session';

interface AuthContextType {
  user: AuthSessionDto['user'] | null;
  accessToken: string | null;
  isLoading: boolean;
  login: (session: AuthSessionDto) => void;
  logout: () => Promise<void>;
  refreshSession: () => Promise<string | null>;
  hasRole: (role: Role) => boolean;
  isAdmin: boolean;
}

const AuthContext = createContext<AuthContextType | undefined>(undefined);

const TOKEN_KEY = 'kashyap_admin_access_token';
const USER_KEY = 'kashyap_admin_user';
const TOKEN_TIMESTAMP_KEY = 'kashyap_token_refreshed_at';
const AUTH_CHANNEL_NAME = 'kashyap_auth_channel';
const REFRESH_LOCK_NAME = 'kashyap_auth_refresh';
const SIGNED_OUT_KEY = 'kashyap_admin_signed_out';
// The access token lasts 15 minutes; renew it a little before that while the tab is being looked at.
const RENEW_AFTER_MS = 12 * 60 * 1000;

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const [user, setUser] = useState<AuthSessionDto['user'] | null>(null);
  const [accessToken, setAccessToken] = useState<string | null>(null);
  const [isLoading, setIsLoading] = useState(true);
  const userRef = useRef(user);
  userRef.current = user;

  // Pages keep the token they started with while the account and its roles are unchanged, so a
  // renewal never clears what someone is typing. apiFetch always sends the newest one.
  const adopt = useCallback((token: string, next: AuthSessionDto['user'] | null, quiet: boolean) => {
    rememberToken(token, next?.id);
    if (quiet && next && JSON.stringify(userRef.current) === JSON.stringify(next)) return;
    setAccessToken(token);
    if (next) setUser(next);
  }, []);

  useEffect(() => {
    if (!accessToken) return;
    const controller = new AbortController();
    const api = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';
    apiFetch(`${api}/auth/mfa/status`, { headers: { Authorization: `Bearer ${accessToken}` }, credentials: 'include', cache: 'no-store', signal: controller.signal })
      .then(response => response.ok ? response.json() : null)
      .then(status => { if (!controller.signal.aborted && status?.required && !status.verified && window.location.pathname !== '/mfa') window.location.href = `/mfa?next=${encodeURIComponent(window.location.pathname + window.location.search)}`; })
      .catch(() => {});
    return () => controller.abort();
  }, [accessToken]);

  // In-flight refresh promise ref to coordinate concurrent refresh attempts within the same tab
  const refreshPromiseRef = useRef<Promise<string | null> | null>(null);
  const broadcastChannelRef = useRef<BroadcastChannel | null>(null);

  // Cross-tab broadcast channel listener for token rotation & session invalidation
  useEffect(() => {
    if (typeof window === 'undefined') return;

    if ('BroadcastChannel' in window) {
      try {
        const channel = new BroadcastChannel(AUTH_CHANNEL_NAME);
        broadcastChannelRef.current = channel;
        channel.onmessage = (event) => {
          if (event.data?.type === 'TOKEN_REFRESHED' && event.data.accessToken && !localStorage.getItem(SIGNED_OUT_KEY) && localStorage.getItem(TOKEN_KEY)===event.data.accessToken) {
            adopt(event.data.accessToken, event.data.user ?? null, true);
          } else if (event.data?.type === 'SESSION_EXPIRED') {
            setAccessToken(null);
            setUser(null);
            if (typeof window !== 'undefined' && window.location.pathname !== '/login') {
              window.location.href = '/login';
            }
          }
        };
      } catch {}
    }

    const handleStorage = (e: StorageEvent) => {
      if (e.key === TOKEN_KEY) {
        if (e.newValue) {
          const stored = localStorage.getItem(USER_KEY);
          adopt(e.newValue, stored ? JSON.parse(stored) : null, true);
          return;
        }
        rememberToken(null);
        setAccessToken(null);
        if (typeof window !== 'undefined' && window.location.pathname !== '/login') {
          window.location.href = '/login';
        }
      } else if (e.key === USER_KEY) {
        setUser(e.newValue ? JSON.parse(e.newValue) : null);
      }
    };
    window.addEventListener('storage', handleStorage);

    return () => {
      window.removeEventListener('storage', handleStorage);
      if (broadcastChannelRef.current) {
        broadcastChannelRef.current.close();
        broadcastChannelRef.current = null;
      }
    };
  }, [adopt]);

  const refreshSession = useCallback(async (quiet = false): Promise<string | null> => {
    if (refreshPromiseRef.current) {
      return refreshPromiseRef.current;
    }

    const executeRefresh = async (): Promise<string | null> => {
      const performNetworkRefresh = async (): Promise<string | null> => {
        if(localStorage.getItem(SIGNED_OUT_KEY))return null;
        const generation=localStorage.getItem('kashyap_chat_outbox_generation');
        try {
          const session = await ApiClient.refreshToken();
          if(localStorage.getItem('kashyap_chat_outbox_generation')!==generation)return null;
          adopt(session.accessToken, session.user, quiet);
          try {
            localStorage.setItem(USER_KEY, JSON.stringify(session.user));
            localStorage.setItem(TOKEN_KEY, session.accessToken);
            localStorage.setItem(TOKEN_TIMESTAMP_KEY, Date.now().toString());
          } catch {}

          if (broadcastChannelRef.current) {
            broadcastChannelRef.current.postMessage({
              type: 'TOKEN_REFRESHED',
              accessToken: session.accessToken,
              user: session.user,
            });
          }
          return session.accessToken;
        } catch (error) {
          if(localStorage.getItem('kashyap_chat_outbox_generation')!==generation)return null;
          // A transient refresh outage keeps encrypted intent and the saved local
          // identity. Only the API can authorize actions; revoked sessions purge it.
          if(!(error instanceof SessionRefreshError)||![401,403].includes(error.status))return null;
          const hadSession = Boolean(localStorage.getItem(USER_KEY));
          rememberToken(null);
          setAccessToken(null);
          setUser(null);
          try {
            localStorage.setItem(SIGNED_OUT_KEY,'1');
            localStorage.removeItem(TOKEN_KEY);
            localStorage.removeItem(USER_KEY);
            localStorage.removeItem(TOKEN_TIMESTAMP_KEY);
          } catch {}
          await purgeBrowserChatOutbox().catch(()=>{});
          if (broadcastChannelRef.current) {
            broadcastChannelRef.current.postMessage({ type: 'SESSION_EXPIRED' });
          }
          const { pathname, search } = window.location;
          if (hadSession && pathname !== '/login') {
            window.location.href = `/login?expired=1&next=${encodeURIComponent(pathname + search)}`;
          }
          return null;
        }
      };

      if (typeof window !== 'undefined' && 'locks' in navigator && navigator.locks) {
        const waitStartedAt = Date.now();
        return await navigator.locks.request(REFRESH_LOCK_NAME, async () => {
          const storedToken = localStorage.getItem(TOKEN_KEY);
          const lastRefresh = Number(localStorage.getItem(TOKEN_TIMESTAMP_KEY) || '0');
          // If another concurrent tab refreshed the token while we were waiting for the lock, reuse that fresh token
          if (storedToken && lastRefresh >= waitStartedAt) {
            const storedUser = localStorage.getItem(USER_KEY);
            adopt(storedToken, storedUser ? JSON.parse(storedUser) : null, quiet);
            return storedToken;
          }
          return await performNetworkRefresh();
        });
      }

      return await performNetworkRefresh();
    };

    refreshPromiseRef.current = executeRefresh().finally(() => {
      refreshPromiseRef.current = null;
    });

    return refreshPromiseRef.current;
  }, [adopt]);

  useEffect(() => {
    setRenewer(() => refreshSession(true));
  }, [refreshSession]);

  useEffect(() => {
    if (!accessToken) return;
    const renewIfDue = () => {
      if (document.visibilityState !== 'visible') return;
      if (Date.now() - Number(localStorage.getItem(TOKEN_TIMESTAMP_KEY) || '0') >= RENEW_AFTER_MS) void renewSession();
    };
    const timer = setInterval(renewIfDue, 30_000);
    document.addEventListener('visibilitychange', renewIfDue);
    return () => {
      clearInterval(timer);
      document.removeEventListener('visibilitychange', renewIfDue);
    };
  }, [accessToken]);

  // Expose refreshSession on window for automated multi-tab E2E testing. Never in a real build:
  // it would hand any script on the page a fresh access token.
  useEffect(() => {
    if (typeof window !== 'undefined' && (process.env.NODE_ENV === 'development' || process.env.NEXT_PUBLIC_E2E_HOOKS === 'true')) {
      (window as any).__kashyap_refreshSession = refreshSession;
    }
  }, [refreshSession]);

  // Initialize session: restore from server via HttpOnly cookie
  useEffect(() => {
    let isMounted = true;

    async function initSession() {
      try {
        // Refreshing replaces the saved token, so pages must not start work with the old one.
        const newAccessToken = await refreshSession();
        if (!newAccessToken && isMounted) {
          // A temporary outage keeps the saved session; a revoked one has already been removed.
          const storedToken = localStorage.getItem(TOKEN_KEY);
          const storedUser = localStorage.getItem(USER_KEY);
          const restored = Boolean(storedToken && storedUser && !localStorage.getItem(SIGNED_OUT_KEY));
          if (restored) rememberToken(storedToken, JSON.parse(storedUser!).id);
          setAccessToken(restored ? storedToken : null);
          setUser(restored ? JSON.parse(storedUser!) : null);
        }
      } catch {
        // Storage or network error
      } finally {
        if (isMounted) {
          setIsLoading(false);
        }
      }
    }

    initSession();

    return () => {
      isMounted = false;
    };
  }, [refreshSession]);

  const login = useCallback((session: AuthSessionDto) => {
    rememberToken(session.accessToken, session.user.id);
    setAccessToken(session.accessToken);
    setUser(session.user);
    try {
      localStorage.removeItem(SIGNED_OUT_KEY);
      localStorage.setItem('kashyap_chat_outbox_generation',crypto.randomUUID());
      localStorage.setItem(TOKEN_KEY, session.accessToken);
      localStorage.setItem(USER_KEY, JSON.stringify(session.user));
      localStorage.setItem(TOKEN_TIMESTAMP_KEY, Date.now().toString());
    } catch {}

    if (broadcastChannelRef.current) {
      broadcastChannelRef.current.postMessage({
        type: 'TOKEN_REFRESHED',
        accessToken: session.accessToken,
        user: session.user,
      });
    }
  }, []);

  const logout = useCallback(async () => {
    const token = latestToken() || accessToken || undefined;
    rememberToken(null);
    // Keep route guards from offering a login form until cleanup/navigation finishes.
    setIsLoading(true);
    setAccessToken(null);
    setUser(null);
    try {
      localStorage.setItem(SIGNED_OUT_KEY,'1');
      localStorage.removeItem(TOKEN_KEY);
      localStorage.removeItem(USER_KEY);
      localStorage.removeItem(TOKEN_TIMESTAMP_KEY);
    } catch {}

    if (broadcastChannelRef.current) {
      broadcastChannelRef.current.postMessage({ type: 'SESSION_EXPIRED' });
    }

    try {
      await purgeBrowserChatOutbox().catch(()=>{});
      await ApiClient.logout(undefined, token);
    } finally { window.location.href = '/login'; }
  }, [accessToken]);

  const hasRole = useCallback(
    (role: Role): boolean => {
      if (!user || !user.roles) return false;
      return user.roles.includes(role);
    },
    [user],
  );

  const isAdmin = Boolean(
    user && user.roles.some(role => [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER].includes(role)),
  );

  return (
    <AuthContext.Provider
      value={{
        user,
        accessToken,
        isLoading,
        login,
        logout,
        refreshSession,
        hasRole,
        isAdmin,
      }}
    >
      {children}
    </AuthContext.Provider>
  );
}

export function useAuth(): AuthContextType {
  const context = useContext(AuthContext);
  if (!context) {
    throw new Error('useAuth must be used within an AuthProvider');
  }
  return context;
}
