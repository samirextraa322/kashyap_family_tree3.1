'use client';

import React, { createContext, useContext, useEffect, useState, useCallback, useRef } from 'react';
import { AuthSessionDto, Role } from '@kashyap/contracts';
import { purgeBrowserChatOutbox } from '../lib/chat-outbox';
import { adoptDrafts, clearPortalDrafts, dropEndedDrafts, hasStoryDraft } from '../lib/browser-drafts';
import { ApiClient, SessionRefreshError } from '../lib/api-client';
import { apiFetch, latestToken, rememberToken, renewSession, setRenewer } from '../lib/session';
import {
  IDLE_FAMILY_ACCESS,
  LOADING_FAMILY_ACCESS,
  isFamilyOnlyAdmin as checkFamilyOnlyAdmin,
  isFamilyRestricted as checkFamilyRestricted,
  needsFamilyLookup,
  pickFamilyAdmin,
  type FamilyAccess,
  type FamilyAdminInfo,
  type FamilyLookupStatus,
} from '../lib/family-admin';
import { parseFamilyBranchesCapability } from '../lib/family-branches';

interface FamilyState {
  ownerId: string | null;
  rolesKey: string;
  status: FamilyLookupStatus;
  family: FamilyAdminInfo | null;
}

interface CapabilitiesState {
  ownerId: string | null;
  status: FamilyLookupStatus;
  familyBranches: boolean;
}

const EMPTY_FAMILY_STATE: FamilyState = {
  ownerId: null,
  rolesKey: '',
  status: 'idle',
  family: null,
};

const EMPTY_CAPABILITIES_STATE: CapabilitiesState = {
  ownerId: null,
  status: 'idle',
  familyBranches: false,
};

interface AuthContextType {
  user: AuthSessionDto['user'] | null;
  accessToken: string | null;
  isLoading: boolean;
  reconnecting: boolean;
  /** The server ended a session that was open here, so the sign-in page can say why. */
  expired: boolean;
  familyAccess: FamilyAccess;
  familyAdmin: FamilyAdminInfo | null;
  isFamilyOnlyAdmin: boolean;
  isFamilyRestricted: boolean;
  familyBranchesEnabled: boolean;
  capabilitiesStatus: FamilyLookupStatus;
  login: (session: AuthSessionDto) => void;
  /** True when this or another open tab of this sign-in holds a story that was not saved. */
  hasUnsavedDraft: () => Promise<boolean>;
  logout: () => Promise<void>;
  refreshSession: () => Promise<string | null>;
  hasRole: (role: Role) => boolean;
  isAdmin: boolean;
}

export const AuthContext = createContext<AuthContextType | undefined>(undefined);

const TOKEN_KEY = 'kashyap_admin_access_token';
const USER_KEY = 'kashyap_admin_user';
const TOKEN_TIMESTAMP_KEY = 'kashyap_token_refreshed_at';
const AUTH_CHANNEL_NAME = 'kashyap_auth_channel';
const REFRESH_LOCK_NAME = 'kashyap_auth_refresh';
const SIGNED_OUT_KEY = 'kashyap_admin_signed_out';
const OUTBOX_GENERATION_KEY = 'kashyap_chat_outbox_generation';
// The access token lasts 15 minutes; renew it a little before that while the tab is being looked at.
const RENEW_AFTER_MS = 12 * 60 * 1000;
const PEER_TOKEN_WAIT_MS = 250;
const RECONNECT_DELAYS_MS = [2_000, 5_000, 10_000, 15_000] as const;

type TokenReply = {
  accessToken: string;
  user: AuthSessionDto['user'] | null;
  refreshedAt: number;
};

function clearLegacyToken() {
  try {
    localStorage.removeItem(TOKEN_KEY);
  } catch {}
}

function readSavedUser(): AuthSessionDto['user'] | null {
  try {
    const raw = localStorage.getItem(USER_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === 'object' && typeof parsed.id === 'string' && Array.isArray(parsed.roles)
      ? (parsed as AuthSessionDto['user'])
      : null;
  } catch {
    return null;
  }
}

function hasSavedIdentity(): boolean {
  try {
    return Boolean(localStorage.getItem(USER_KEY)) && !localStorage.getItem(SIGNED_OUT_KEY);
  } catch {
    return false;
  }
}

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const [user, setUser] = useState<AuthSessionDto['user'] | null>(null);
  const [accessToken, setAccessToken] = useState<string | null>(null);
  const [isLoading, setIsLoading] = useState(true);
  const [reconnecting, setReconnecting] = useState(false);
  const [expired, setExpired] = useState(false);
  const [familyState, setFamilyState] = useState<FamilyState>(EMPTY_FAMILY_STATE);
  const [capabilitiesState, setCapabilitiesState] = useState<CapabilitiesState>(EMPTY_CAPABILITIES_STATE);
  const familySeqRef = useRef(0);
  const capabilitiesSeqRef = useRef(0);
  const userRef = useRef(user);
  userRef.current = user;
  const accessTokenRef = useRef(accessToken);
  accessTokenRef.current = accessToken;
  const reconnectingRef = useRef(reconnecting);
  reconnectingRef.current = reconnecting;
  const mountedRef = useRef(true);
  const signedOutRef = useRef(false);

  const clearFamilyState = useCallback(() => {
    familySeqRef.current += 1;
    capabilitiesSeqRef.current += 1;
    setFamilyState(EMPTY_FAMILY_STATE);
    setCapabilitiesState(EMPTY_CAPABILITIES_STATE);
  }, []);

  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
    };
  }, []);

  // Pages keep the token they started with while the account and its roles are unchanged, so a
  // renewal never clears what someone is typing. apiFetch always sends the newest one.
  const adopt = useCallback((token: string, next: AuthSessionDto['user'] | null, quiet: boolean) => {
    if (userRef.current && next && userRef.current.id !== next.id) clearPortalDrafts();
    rememberToken(token, next?.id);
    if (
      quiet &&
      accessTokenRef.current &&
      !reconnectingRef.current &&
      next &&
      JSON.stringify(userRef.current) === JSON.stringify(next)
    ) {
      return;
    }
    reconnectingRef.current = false;
    setReconnecting(false);
    accessTokenRef.current = token;
    setAccessToken(token);
    if (next) setUser(next);
  }, []);

  useEffect(() => {
    if (!accessToken) return;
    const controller = new AbortController();
    const api = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';
    apiFetch(`${api}/auth/mfa/status`, { headers: { Authorization: `Bearer ${accessToken}` }, credentials: 'include', cache: 'no-store', signal: controller.signal })
      .then(response => response.ok ? response.json() : null)
      .then(status => { if (!controller.signal.aborted && status?.required && !status.verified && !['/mfa', '/login'].includes(window.location.pathname)) window.location.href = `/mfa?next=${encodeURIComponent(window.location.pathname + window.location.search)}`; })
      .catch(() => {});
    return () => controller.abort();
  }, [accessToken]);

  // In-flight refresh promise ref to coordinate concurrent refresh attempts within the same tab
  const refreshPromiseRef = useRef<Promise<string | null> | null>(null);
  const broadcastChannelRef = useRef<BroadcastChannel | null>(null);
  const lastRefreshedAtRef = useRef<number>(0);
  const tokenWaitersRef = useRef<Set<(reply: TokenReply) => void>>(new Set());
  const draftWaiterRef = useRef<(() => void) | null>(null);

  const notifyTokenWaiters = useCallback((reply: TokenReply) => {
    Array.from(tokenWaitersRef.current).forEach((waiter) => {
      waiter(reply);
    });
  }, []);

  const requestTokenFromPeers = useCallback((minRefreshedAt: number): Promise<TokenReply | null> => {
    const channel = broadcastChannelRef.current;
    if (!channel) return Promise.resolve(null);
    return new Promise((resolve) => {
      let settled = false;
      const finish = (reply: TokenReply | null) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        tokenWaitersRef.current.delete(onReply);
        resolve(reply);
      };
      const onReply = (reply: TokenReply) => {
        if (reply.refreshedAt >= minRefreshedAt) {
          finish(reply);
        }
      };
      const timer = setTimeout(() => finish(null), PEER_TOKEN_WAIT_MS);
      tokenWaitersRef.current.add(onReply);
      try {
        channel.postMessage({
          type: 'REQUEST_TOKEN',
          minRefreshedAt,
          generation: localStorage.getItem(OUTBOX_GENERATION_KEY),
        });
      } catch {
        finish(null);
      }
    });
  }, []);

  // Cross-tab broadcast channel listener for token rotation & session invalidation
  useEffect(() => {
    if (typeof window === 'undefined') return;
    clearLegacyToken();

    if ('BroadcastChannel' in window) {
      try {
        const channel = new BroadcastChannel(AUTH_CHANNEL_NAME);
        broadcastChannelRef.current = channel;
        channel.onmessage = (event) => {
          const data = event.data;
          if (!data?.type) return;
          if (data.type === 'SESSION_EXPIRED') {
            clearPortalDrafts();
            signedOutRef.current = true;
            reconnectingRef.current = false;
            setReconnecting(false);
            accessTokenRef.current = null;
            rememberToken(null);
            lastRefreshedAtRef.current = 0;
            clearFamilyState();
            setAccessToken(null);
            setUser(null);
            if (window.location.pathname !== '/login') {
              window.location.href = '/login';
            }
            return;
          }
          if (localStorage.getItem(SIGNED_OUT_KEY)) return;
          if (data.generation !== localStorage.getItem(OUTBOX_GENERATION_KEY)) return;

          if (data.type === 'DRAFT_QUESTION') {
            if (hasStoryDraft()) channel.postMessage({ type: 'DRAFT_HELD', generation: data.generation });
            return;
          }
          if (data.type === 'DRAFT_HELD') {
            draftWaiterRef.current?.();
            return;
          }

          if (data.type === 'REQUEST_TOKEN') {
            const current = latestToken();
            const minRefreshedAt = typeof data.minRefreshedAt === 'number' ? data.minRefreshedAt : 0;
            if (current && lastRefreshedAtRef.current >= minRefreshedAt) {
              channel.postMessage({
                type: 'TOKEN_RESPONSE',
                accessToken: current,
                user: userRef.current,
                refreshedAt: lastRefreshedAtRef.current,
                generation: localStorage.getItem(OUTBOX_GENERATION_KEY),
              });
            }
            return;
          }

          if (
            (data.type === 'TOKEN_REFRESHED' || data.type === 'TOKEN_RESPONSE') &&
            typeof data.accessToken === 'string' &&
            data.accessToken
          ) {
            const refreshedAt = typeof data.refreshedAt === 'number' ? data.refreshedAt : Date.now();
            if (refreshedAt > lastRefreshedAtRef.current) {
              lastRefreshedAtRef.current = refreshedAt;
            }
            const nextUser = data.user ?? null;
            if (data.type === 'TOKEN_REFRESHED') {
              adopt(data.accessToken, nextUser, true);
            }
            notifyTokenWaiters({ accessToken: data.accessToken, user: nextUser, refreshedAt });
          }
        };
      } catch {}
    }

    const handleStorage = (e: StorageEvent) => {
      if (e.key === SIGNED_OUT_KEY && e.newValue) {
        clearPortalDrafts();
        signedOutRef.current = true;
        reconnectingRef.current = false;
        setReconnecting(false);
        accessTokenRef.current = null;
        rememberToken(null);
        lastRefreshedAtRef.current = 0;
        clearFamilyState();
        setAccessToken(null);
        setUser(null);
        if (window.location.pathname !== '/login') {
          window.location.href = '/login';
        }
      } else if (e.key === USER_KEY) {
        if (!e.newValue) {
          clearPortalDrafts();
          reconnectingRef.current = false;
          setReconnecting(false);
          clearFamilyState();
          setUser(null);
          return;
        }
        try {
          const parsed = JSON.parse(e.newValue);
          if (parsed?.id !== userRef.current?.id) {
            if (userRef.current) clearPortalDrafts();
            clearFamilyState();
          }
          setUser(parsed);
        } catch {
          clearPortalDrafts();
          clearFamilyState();
          setUser(null);
        }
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
  }, [adopt, clearFamilyState, notifyTokenWaiters]);

  const refreshSession = useCallback(async (quiet = false): Promise<string | null> => {
    if (refreshPromiseRef.current) {
      return refreshPromiseRef.current;
    }

    const executeRefresh = async (): Promise<string | null> => {
      const performNetworkRefresh = async (): Promise<string | null> => {
        if (localStorage.getItem(SIGNED_OUT_KEY) || signedOutRef.current) return null;
        const generation = localStorage.getItem(OUTBOX_GENERATION_KEY);
        const refreshedBefore = lastRefreshedAtRef.current;
        try {
          const session = await ApiClient.refreshToken();
          if (
            localStorage.getItem(SIGNED_OUT_KEY) ||
            signedOutRef.current ||
            localStorage.getItem(OUTBOX_GENERATION_KEY) !== generation
          ) {
            return null;
          }
          const refreshedAt = Date.now();
          lastRefreshedAtRef.current = refreshedAt;
          adopt(session.accessToken, session.user, quiet);
          try {
            localStorage.removeItem(TOKEN_KEY);
            localStorage.setItem(USER_KEY, JSON.stringify(session.user));
            localStorage.setItem(TOKEN_TIMESTAMP_KEY, refreshedAt.toString());
          } catch {}

          if (broadcastChannelRef.current) {
            broadcastChannelRef.current.postMessage({
              type: 'TOKEN_REFRESHED',
              accessToken: session.accessToken,
              user: session.user,
              refreshedAt,
              generation,
            });
          }
          return session.accessToken;
        } catch (error) {
          if (
            localStorage.getItem(OUTBOX_GENERATION_KEY) !== generation ||
            localStorage.getItem(SIGNED_OUT_KEY) ||
            signedOutRef.current
          ) {
            return null;
          }
          // Another tab may have provided a fresh token while this request was in flight.
          if (lastRefreshedAtRef.current > refreshedBefore && latestToken()) {
            return latestToken();
          }
          // A transient refresh outage keeps encrypted intent and the saved local
          // identity. Only the API can authorize actions; revoked sessions purge it.
          if (!(error instanceof SessionRefreshError) || ![401, 403].includes(error.status)) {
            const saved = readSavedUser();
            if (saved && !localStorage.getItem(SIGNED_OUT_KEY) && !signedOutRef.current && mountedRef.current) {
              if (!userRef.current) setUser(saved);
              if (!accessTokenRef.current) {
                rememberToken(null);
                setAccessToken(null);
              }
              reconnectingRef.current = true;
              setReconnecting(true);
            }
            return null;
          }
          clearPortalDrafts();
          signedOutRef.current = true;
          reconnectingRef.current = false;
          setReconnecting(false);
          accessTokenRef.current = null;
          const hadSession = Boolean(localStorage.getItem(USER_KEY));
          setExpired(hadSession);
          rememberToken(null);
          lastRefreshedAtRef.current = 0;
          clearFamilyState();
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
          if (localStorage.getItem(SIGNED_OUT_KEY)) return null;
          const lastRefresh = Number(localStorage.getItem(TOKEN_TIMESTAMP_KEY) || '0');
          // If another tab refreshed while we waited for the lock, reuse its in-memory
          // token via BroadcastChannel rather than sending the rotated cookie again.
          if (lastRefresh >= waitStartedAt) {
            const current = latestToken();
            const reused =
              current && lastRefreshedAtRef.current >= waitStartedAt
                ? { accessToken: current, user: userRef.current, refreshedAt: lastRefreshedAtRef.current }
                : await requestTokenFromPeers(waitStartedAt);
            if (reused) {
              lastRefreshedAtRef.current = Math.max(lastRefreshedAtRef.current, reused.refreshedAt);
              adopt(reused.accessToken, reused.user, quiet);
              return reused.accessToken;
            }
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
  }, [adopt, clearFamilyState, requestTokenFromPeers]);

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

  useEffect(() => {
    if (!reconnecting) return;
    let stopped = false;
    let attempt = 0;
    let timer: ReturnType<typeof setTimeout> | null = null;

    const clearTimer = () => {
      if (timer !== null) {
        clearTimeout(timer);
        timer = null;
      }
    };

    const schedule = () => {
      clearTimer();
      if (stopped || signedOutRef.current || !hasSavedIdentity()) return;
      const delay = RECONNECT_DELAYS_MS[Math.min(attempt, RECONNECT_DELAYS_MS.length - 1)];
      timer = setTimeout(() => {
        timer = null;
        void runAttempt();
      }, delay);
    };

    const runAttempt = async () => {
      if (stopped || signedOutRef.current || !hasSavedIdentity()) return;
      if (refreshPromiseRef.current) return;
      clearTimer();
      attempt += 1;
      const token = await refreshSession();
      if (stopped || signedOutRef.current || token || !reconnectingRef.current || !hasSavedIdentity()) return;
      schedule();
    };

    const onOnline = () => {
      if (!stopped && !signedOutRef.current && hasSavedIdentity()) void runAttempt();
    };
    const onVisibility = () => {
      if (
        document.visibilityState === 'visible' &&
        !stopped &&
        !signedOutRef.current &&
        hasSavedIdentity()
      ) {
        void runAttempt();
      }
    };

    schedule();
    window.addEventListener('online', onOnline);
    document.addEventListener('visibilitychange', onVisibility);
    return () => {
      stopped = true;
      clearTimer();
      window.removeEventListener('online', onOnline);
      document.removeEventListener('visibilitychange', onVisibility);
    };
  }, [reconnecting, refreshSession]);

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
        clearLegacyToken();
        dropEndedDrafts();
        // Refreshing restores the access token into memory from the HttpOnly cookie.
        const newAccessToken = await refreshSession();
        if (!newAccessToken && isMounted && !reconnectingRef.current && !latestToken()) {
          rememberToken(null);
          lastRefreshedAtRef.current = 0;
          accessTokenRef.current = null;
          setAccessToken(null);
          setUser(null);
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
    const refreshedAt = Date.now();
    const generation = crypto.randomUUID();
    // Nothing kept before this sign-in belongs to it. Queued messages go too when the account is another one.
    clearPortalDrafts();
    const before = readSavedUser();
    if (before && before.id !== session.user.id) void purgeBrowserChatOutbox().catch(() => {});
    signedOutRef.current = false;
    reconnectingRef.current = false;
    setReconnecting(false);
    setExpired(false);
    lastRefreshedAtRef.current = refreshedAt;
    accessTokenRef.current = session.accessToken;
    rememberToken(session.accessToken, session.user.id);
    clearFamilyState();
    setAccessToken(session.accessToken);
    setUser(session.user);
    try {
      localStorage.removeItem(TOKEN_KEY);
      localStorage.removeItem(SIGNED_OUT_KEY);
      localStorage.setItem(OUTBOX_GENERATION_KEY, generation);
      localStorage.setItem(USER_KEY, JSON.stringify(session.user));
      localStorage.setItem(TOKEN_TIMESTAMP_KEY, refreshedAt.toString());
    } catch {}
    adoptDrafts();

    if (broadcastChannelRef.current) {
      broadcastChannelRef.current.postMessage({
        type: 'TOKEN_REFRESHED',
        accessToken: session.accessToken,
        user: session.user,
        refreshedAt,
        generation,
      });
    }
  }, [clearFamilyState]);

  const hasUnsavedDraft = useCallback(async () => {
    if (hasStoryDraft()) return true;
    const channel = broadcastChannelRef.current;
    if (!channel) return false;
    // The other tabs keep their own drafts, and this sign-out removes those too.
    return new Promise<boolean>((resolve) => {
      const finish = (held: boolean) => {
        clearTimeout(timer);
        draftWaiterRef.current = null;
        resolve(held);
      };
      const timer = setTimeout(() => finish(false), PEER_TOKEN_WAIT_MS);
      draftWaiterRef.current = () => finish(true);
      channel.postMessage({ type: 'DRAFT_QUESTION', generation: localStorage.getItem(OUTBOX_GENERATION_KEY) });
    });
  }, []);

  const logout = useCallback(async () => {
    clearPortalDrafts();
    const token = latestToken() || accessToken || undefined;
    signedOutRef.current = true;
    reconnectingRef.current = false;
    setReconnecting(false);
    accessTokenRef.current = null;
    rememberToken(null);
    lastRefreshedAtRef.current = 0;
    clearFamilyState();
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
  }, [accessToken, clearFamilyState]);

  const userId = user?.id ?? null;
  const userRolesKey = (user?.roles ?? []).slice().sort().join(',');

  useEffect(() => {
    const roles = userRef.current?.roles ?? [];
    if (!userId || !accessToken || !needsFamilyLookup(roles)) {
      if (familyState.ownerId !== null || familyState.status !== 'idle') {
        familySeqRef.current += 1;
        setFamilyState(EMPTY_FAMILY_STATE);
      }
      return;
    }
    if (
      familyState.ownerId === userId &&
      familyState.rolesKey === userRolesKey &&
      (familyState.status === 'ready' || familyState.status === 'error')
    ) {
      return;
    }
    const controller = new AbortController();
    const requestSeq = ++familySeqRef.current;
    setFamilyState({ ownerId: userId, rolesKey: userRolesKey, status: 'loading', family: null });
    ApiClient.getMyFamilies(accessToken, controller.signal)
      .then((payload) => {
        if (controller.signal.aborted || familySeqRef.current !== requestSeq || userRef.current?.id !== userId) {
          return;
        }
        const family = pickFamilyAdmin(payload);
        setFamilyState({ ownerId: userId, rolesKey: userRolesKey, status: 'ready', family });
      })
      .catch(() => {
        if (controller.signal.aborted || familySeqRef.current !== requestSeq || userRef.current?.id !== userId) {
          return;
        }
        setFamilyState({ ownerId: userId, rolesKey: userRolesKey, status: 'error', family: null });
      });
    return () => {
      controller.abort();
    };
  }, [userId, accessToken, userRolesKey, familyState.ownerId, familyState.rolesKey, familyState.status]);

  useEffect(() => {
    if (!userId || !accessToken) {
      if (capabilitiesState.ownerId !== null || capabilitiesState.status !== 'idle') {
        capabilitiesSeqRef.current += 1;
        setCapabilitiesState(EMPTY_CAPABILITIES_STATE);
      }
      return;
    }
    if (
      capabilitiesState.ownerId === userId &&
      (capabilitiesState.status === 'ready' || capabilitiesState.status === 'error')
    ) {
      return;
    }
    const controller = new AbortController();
    const requestSeq = ++capabilitiesSeqRef.current;
    const api = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';
    setCapabilitiesState({ ownerId: userId, status: 'loading', familyBranches: false });
    apiFetch(`${api}/capabilities`, {
      headers: { Authorization: `Bearer ${accessToken}` },
      credentials: 'include',
      cache: 'no-store',
      signal: controller.signal,
    })
      .then((res) => (res.ok ? res.json() : Promise.reject(new Error('capabilities unavailable'))))
      .then((payload: unknown) => {
        if (controller.signal.aborted || capabilitiesSeqRef.current !== requestSeq || userRef.current?.id !== userId) {
          return;
        }
        setCapabilitiesState({
          ownerId: userId,
          status: 'ready',
          familyBranches: parseFamilyBranchesCapability(payload),
        });
      })
      .catch(() => {
        if (controller.signal.aborted || capabilitiesSeqRef.current !== requestSeq || userRef.current?.id !== userId) {
          return;
        }
        setCapabilitiesState({ ownerId: userId, status: 'error', familyBranches: false });
      });
    return () => {
      controller.abort();
    };
  }, [userId, accessToken, capabilitiesState.ownerId, capabilitiesState.status]);

  const currentRoles = user?.roles ?? [];
  const familyAccess: FamilyAccess = !user || !needsFamilyLookup(currentRoles)
    ? IDLE_FAMILY_ACCESS
    : familyState.ownerId === user.id && familyState.rolesKey === userRolesKey
    ? { status: familyState.status, family: familyState.family }
    : LOADING_FAMILY_ACCESS;
  const familyOnlyAdmin = checkFamilyOnlyAdmin(currentRoles, familyAccess);
  const familyRestricted = checkFamilyRestricted(currentRoles, familyAccess);
  const familyAdmin = familyOnlyAdmin ? familyAccess.family : null;
  const capabilitiesStatus: FamilyLookupStatus =
    !user || capabilitiesState.ownerId !== user.id ? 'idle' : capabilitiesState.status;
  const familyBranchesEnabled =
    user !== null &&
    capabilitiesState.ownerId === user.id &&
    capabilitiesState.status === 'ready' &&
    capabilitiesState.familyBranches === true;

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
        reconnecting,
        expired,
        familyAccess,
        familyAdmin,
        isFamilyOnlyAdmin: familyOnlyAdmin,
        isFamilyRestricted: familyRestricted,
        familyBranchesEnabled,
        capabilitiesStatus,
        login,
        hasUnsavedDraft,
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
