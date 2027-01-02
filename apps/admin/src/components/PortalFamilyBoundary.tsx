'use client';

import React, { createContext, useContext, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { Role } from '@kashyap/contracts';
import { AuthContext, useAuth } from '../context/auth-context';
import { apiFetch, configureFamilyScope } from '../lib/session';
import { ErrorState } from './ui/ErrorState';
import { administrableFamilies, localPortalRoles, portalBoundaryDecision, choosePortalFamily, isSystemPage, type PortalFamily } from '../lib/portal-family';

interface Scope {
  enabled: boolean;
  families: PortalFamily[];
  selected: PortalFamily | null;
  system: boolean;
}
const FamilyContext = createContext<Scope | null>(null);
const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';
const useBrowserLayoutEffect = typeof window === 'undefined' ? useEffect : useLayoutEffect;

function destination(familyId: string, system: boolean) {
  const url = new URL(window.location.href);
  if (system) url.pathname = '/';
  url.searchParams.set('family', familyId);
  window.location.assign(url.href);
}


export function usePortalFamilyLabel(): string | null {
  const scope = useContext(FamilyContext);
  if (!scope?.enabled) return null;
  return scope.system ? 'System administration · No family' : scope.selected?.nameEnglish || 'Family';
}

export function PortalFamilySelector() {
  const scope = useContext(FamilyContext);
  if (!scope?.enabled) return null;
  return <div className="border-b border-[#EDE3CF] px-5 py-3 text-sm">
    {scope.system && <p className="mb-2 text-[#6B5F54]">System administration · No family</p>}
    {scope.families.length === 1 && !scope.system ? <p className="break-words font-semibold">{scope.selected?.nameEnglish || 'Family'}</p> :
      <label className="block">Family
        <select aria-label="Family" className="mt-1 w-full min-w-0 rounded border border-[#EDE3CF] bg-white p-2" value={scope.selected?.familyId ?? ''}
          onChange={event => { const id = event.target.value; event.target.value = scope.selected?.familyId ?? ''; if (id) destination(id, scope.system); }}>
          <option value="">Choose a family</option>
          {scope.families.map(family => <option key={family.familyId} value={family.familyId}>{family.nameEnglish || 'Family'}</option>)}
        </select>
      </label>}
  </div>;
}

/** Pages mount only after scope is verified. Switching creates a new document, including all caches/forms. */
export function PortalFamilyBoundary({ children }: { children: React.ReactNode }) {
  const auth = useAuth();
  const [state, setState] = useState<{ owner: string; scope: Scope } | null>(null);
  const [activatedOwner, setActivatedOwner] = useState<string | null>(null);
  const [failed, setFailed] = useState(false);
  const dirty = useRef(false);
  const [renewal, setRenewal] = useState(0);
  useEffect(() => {
    const renewed = () => setRenewal(value => value + 1);
    window.addEventListener('portal-session-renewed', renewed);
    return () => window.removeEventListener('portal-session-renewed', renewed);
  }, []);
  const userId = auth.user?.id;
  const token = auth.accessToken;

  useEffect(() => {
    if (!userId || !token) return;
    const controller = new AbortController();
    setFailed(false);
    // Refreshes revalidate the directory, without choosing a different place.
    async function load() {
      const response = await apiFetch(`${API}/capabilities`, { headers: { Authorization: `Bearer ${token}` }, signal: controller.signal, cache: 'no-store' });
      if (!response.ok) throw new Error('Unavailable');
      const capabilities = await response.json();
      const enabled = capabilities.severalFamilies === true;
      if (!enabled && !controller.signal.aborted) setActivatedOwner(null);
      let scope: Scope = { enabled, families: [], selected: null, system: false };
      if (enabled) {
        if (!controller.signal.aborted) setActivatedOwner(userId!);
        const mine = await apiFetch(`${API}/families/mine`, { headers: { Authorization: `Bearer ${token}` }, signal: controller.signal, cache: 'no-store' });
        if (!mine.ok) throw new Error('Unavailable');
        const families = administrableFamilies(await mine.json());
        const requested = new URL(window.location.href).searchParams.get('family');
        const system = isSystemPage(window.location.pathname) && auth.user?.roles.includes(Role.SUPER_ADMIN) === true;
        const selected = system ? null : choosePortalFamily(families, requested);
        scope = { enabled, families, selected, system };
        if (system && requested !== null) {
          const url = new URL(window.location.href);
          url.searchParams.delete('family');
          window.history.replaceState(window.history.state, '', url);
        }
        if (selected && requested === null) {
          const url = new URL(window.location.href);
          url.searchParams.set('family', selected.familyId);
          window.history.replaceState(window.history.state, '', url);
        }
      }
      if (controller.signal.aborted) return;
      configureFamilyScope(enabled, scope.selected?.familyId ?? null, scope.system, scope.selected?.placeVersion);
      setState({ owner: userId!, scope });
    }
    void load().catch(() => { if (!controller.signal.aborted) setFailed(true); });
    return () => controller.abort();
  }, [userId, token, auth.user?.roles, renewal]);

  const scope = state && state.owner === userId ? state.scope : null;
  useBrowserLayoutEffect(() => {
    if (!scope?.enabled) return;
    const onInput = (event: Event) => {
      if (event.target instanceof HTMLElement && event.target.matches('input, textarea, select, [contenteditable]') && !(event.target instanceof HTMLSelectElement && event.target.getAttribute('aria-label') === 'Family')) dirty.current = true;
    };
    const beforeUnload = (event: BeforeUnloadEvent) => {
      if (!dirty.current) return;
      event.preventDefault();
      event.returnValue = '';
    };
    const onClick = (event: MouseEvent) => {
      const anchor = event.target instanceof Element ? event.target.closest('a') : null;
      if (!anchor || anchor.download || event.defaultPrevented || event.button !== 0) return;
      const url = new URL(anchor.href, window.location.href);
      if (url.origin !== window.location.origin || url.pathname === '/login' || anchor.getAttribute('href')?.startsWith('#')) return;
      if (isSystemPage(url.pathname) && auth.user?.roles.includes(Role.SUPER_ADMIN)) url.searchParams.delete('family');
      else if (!url.searchParams.has('family') && scope.selected) url.searchParams.set('family', scope.selected.familyId);
      // Modified clicks still open an address containing the scope.
      anchor.href = url.href;
      if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey || anchor.target === '_blank') return;
      event.preventDefault();
      event.stopPropagation();
      window.location.assign(url.href);
    };
    const decorateLinks = () => {
      document.querySelectorAll<HTMLAnchorElement>('a[href]').forEach(anchor => {
        const raw = anchor.getAttribute('href');
        if (!raw || raw.startsWith('#') || anchor.download) return;
        const url = new URL(anchor.href, window.location.href);
        if (url.origin !== window.location.origin || url.pathname === '/login') return;
        if (isSystemPage(url.pathname) && auth.user?.roles.includes(Role.SUPER_ADMIN)) url.searchParams.delete('family');
        else if (!url.searchParams.has('family') && scope.selected) url.searchParams.set('family', scope.selected.familyId);
        if (anchor.href !== url.href) anchor.href = url.href;
      });
    };
    decorateLinks();
    const observer = new MutationObserver(decorateLinks);
    observer.observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: ['href'] });
    const onPop = () => window.location.reload();
    document.addEventListener('input', onInput, true);
    document.addEventListener('change', onInput, true);
    document.addEventListener('click', onClick, true);
    window.addEventListener('beforeunload', beforeUnload);
    window.addEventListener('popstate', onPop);
    return () => {
      observer.disconnect();
      document.removeEventListener('input', onInput, true);
      document.removeEventListener('change', onInput, true);
      document.removeEventListener('click', onClick, true);
      window.removeEventListener('beforeunload', beforeUnload);
      window.removeEventListener('popstate', onPop);
    };
  }, [scope, auth.user?.roles]);

  if (!auth.user || ['/login', '/mfa'].includes(typeof window === 'undefined' ? '' : window.location.pathname)) return <>{children}</>;
  const decision = portalBoundaryDecision(activatedOwner === userId, Boolean(scope?.enabled), failed);
  if (decision === 'legacy') return <>{children}</>;
  if (decision === 'unavailable') return <main className="mx-auto w-full max-w-md p-4">
    <ErrorState message="Family not available." onRetry={() => { setFailed(false); setRenewal(value => value + 1); }} />
  </main>;
  if (decision === 'pending' || !scope) return <main className="p-6" aria-busy="true">Loading…</main>;
  if (!scope.enabled) return <>{children}</>;
  if (!scope.selected && !scope.system) {
    const requested = typeof window !== 'undefined' && new URL(window.location.href).searchParams.has('family');
    return <FamilyContext.Provider value={scope}><main className="mx-auto w-full max-w-md p-4">
      {requested || scope.families.length === 0 ? <p>Family not available.</p> : <><h1 className="mb-4 text-xl font-semibold">Choose a family to continue</h1><PortalFamilySelector /></>}
      {auth.user?.roles.includes(Role.SUPER_ADMIN) && <a className="mt-4 block underline" href="/settings">System administration · No family</a>}
    </main></FamilyContext.Provider>;
  }
  const selected = scope.selected;
  // The directory supplies only explicit local authority. Account roles never fill gaps.
  const roles: Role[] = scope.system ? [Role.SUPER_ADMIN] : localPortalRoles(selected) as Role[];
  const family = selected && (selected.rights?.owner || selected.rights?.admin) ? {
    familyId: selected.familyId, name: selected.nameEnglish || 'Family', role: selected.rights?.owner ? 'OWNER' as const : 'ADMIN' as const,
  } : null;
  const value = { ...auth, user: auth.user ? { ...auth.user, roles } : null,
    familyAccess: { status: 'ready' as const, family, localRights: scope.system ? undefined : selected?.rights ?? {owner:false,admin:false,assignments:[]} }, familyAdmin: family,
    isFamilyOnlyAdmin: Boolean(family), isFamilyRestricted: !scope.system && Boolean(family) && roles.length === 0,
    isAdmin: scope.system || Boolean(family) || roles.length > 0,
    hasRole: (role: Role) => roles.includes(role),
  };
  return <FamilyContext.Provider value={scope}><AuthContext.Provider value={value}>
    <div onInputCapture={event => { if (!(event.target instanceof HTMLSelectElement && event.target.getAttribute('aria-label') === 'Family')) dirty.current = true; }} key={selected ? `${selected.familyId}:${selected.placeVersion ?? ''}` : 'system'}>{children}</div>
  </AuthContext.Provider></FamilyContext.Provider>;
}
