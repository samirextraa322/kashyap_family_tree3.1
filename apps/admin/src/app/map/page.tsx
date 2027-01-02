'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import { MapPin, RefreshCw } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { useAsk } from '../../components/confirm';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel } from '../../lib/format';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  EmptyState,
  ErrorState,
  Field,
  Input,
  PageContainer,
  PageHeader,
  Select,
  Skeleton,
  Tabs,
  type TabItem,
} from '../../components/ui';
import { apiFetch } from '../../lib/session';

const API = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';
const empty = {
  title: '',
  district: '',
  municipality: '',
  latitude: '',
  longitude: '',
  visibility: 'PRIVATE',
  mapConsent: false,
  protectedLocation: false,
  version: 0,
};

type MapTab = 'map' | 'mine' | 'queue';

export default function HouseholdMapPage() {
  const { accessToken, isLoading, user } = useAuth();
  const ask = useAsk();
  const [activeTab, setActiveTab] = useState<MapTab>('map');
  const [points, setPoints] = useState<Array<Record<string, any>>>([]);
  const [mine, setMine] = useState<Record<string, any> | null>(null);
  /** Whose own record has been read: nothing can be saved over one that has not. */
  const [mineReadFor, setMineReadFor] = useState<string | null>(null);
  const signedIn = Boolean(accessToken);
  const [form, setForm] = useState(empty);
  /** Which account's record, at which version, the form was last filled from. */
  const filledFrom = useRef('');
  const [queue, setQueue] = useState<Array<Record<string, any>>>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [busy, setBusy] = useState(false);
  const [branches, setBranches] = useState<Array<{ id: string; nameNepali: string; nameEnglish?: string }>>([]);
  const [branch, setBranch] = useState('');
  const [district, setDistrict] = useState('');
  const [zoom, setZoom] = useState(1);

  const request = useCallback(
    async (path: string, method = 'GET', body?: unknown) => {
      const r = await apiFetch(`${API}/map${path}`, {
        method,
        headers: {
          'Content-Type': 'application/json',
          ...(accessToken ? { Authorization: `Bearer ${accessToken}` } : {}),
        },
        ...(body ? { body: JSON.stringify(body) } : {}),
      });
      // "You have no location yet" comes back as an empty answer.
      const text = await r.text();
      const data = text ? JSON.parse(text) : null;
      if (!r.ok) throw new Error(data?.message || 'Map request failed');
      return data;
    },
    // The account, not its token: a renewed sign-in must not refill the form.
    [user?.id, signedIn], // eslint-disable-line react-hooks/exhaustive-deps
  );

  const load = useCallback(async () => {
    if (isLoading || !accessToken) return;
    setLoading(true);
    try {
      const q = new URLSearchParams({
        ...(branch ? { branchId: branch } : {}),
        ...(district ? { district } : {}),
      });
      const [householdsRes, record, queueRes] = await Promise.all([
        request(`/households?${q}`),
        request('/mine'),
        request('/review-queue'),
      ]);
      setPoints(householdsRes.data);
      setMine(record);
      setMineReadFor(user?.id ?? null);
      // Only a record not yet in the form fills it: a filter or a refresh keeps what is being typed.
      const read = `${user?.id}:${record?.version}`;
      if (record && filledFrom.current !== read) {
        filledFrom.current = read;
        setForm({
          title: record.title,
          district: record.district,
          municipality: record.municipality,
          latitude: record.approx_latitude ?? '',
          longitude: record.approx_longitude ?? '',
          visibility: record.visibility,
          mapConsent: record.map_consent,
          protectedLocation: record.protected_location,
          version: record.version,
        });
      }
      setQueue(queueRes);
      setError('');
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setLoading(false);
    }
  }, [request, isLoading, signedIn, branch, district]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    void load();
  }, [load]);

  useEffect(() => {
    ApiClient.listBranches()
      .then(setBranches)
      .catch(() => {});
  }, []);

  async function action(work: () => Promise<void>) {
    if (!accessToken) return;
    setBusy(true);
    setError('');
    try {
      await work();
      await load();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  const lats = points.map((p) => p.approxLatitude);
  const lngs = points.map((p) => p.approxLongitude);
  const minLat = points.length ? Math.min(...lats) - 0.2 : 26;
  const maxLat = points.length ? Math.max(...lats) + 0.2 : 31;
  const minLng = points.length ? Math.min(...lngs) - 0.2 : 80;
  const maxLng = points.length ? Math.max(...lngs) + 0.2 : 89;

  const tabs: TabItem<MapTab>[] = [
    { id: 'map', label: 'Map and localities', count: points.length, icon: MapPin },
    ...(accessToken && !isLoading ? [{ id: 'mine' as const, label: 'Your locality' }] : []),
    ...(accessToken && !isLoading
      ? [{ id: 'queue' as const, label: 'Review queue', count: queue.length }]
      : []),
  ];

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Community"
        title="Household map"
        description="Locations are generalized and do not identify an exact home. No device location permission is needed."
        actions={
          <Button variant="outline" size="sm" onClick={() => void load()}>
            <RefreshCw className="h-3.5 w-3.5" aria-hidden="true" />
            Refresh map
          </Button>
        }
      />

      {error && (
        <ErrorState
          title="Map request failed"
          message={error}
          onRetry={() => void load()}
        />
      )}
      {notice && <Alert variant="success">{notice}</Alert>}

      <Tabs items={tabs} value={activeTab} onChange={setActiveTab} ariaLabel="Household map sections" />

      {activeTab === 'map' && (
        <div role="tabpanel" id="panel-map" aria-labelledby="tab-map" className="space-y-4">
          <div className="flex flex-wrap items-end gap-3">
            <Field label="Branch" htmlFor="map-branch">
              <Select id="map-branch" value={branch} onChange={(e) => setBranch(e.target.value)}>
                <option value="">All permitted branches</option>
                {branches.map((b) => (
                  <option key={b.id} value={b.id}>
                    {b.nameEnglish || b.nameNepali}
                  </option>
                ))}
              </Select>
            </Field>
            <Field label="District filter" htmlFor="map-district">
              <Input
                id="map-district"
                placeholder="Filter by district..."
                value={district}
                onChange={(e) => setDistrict(e.target.value)}
              />
            </Field>
          </div>

          <Card className="overflow-hidden">
            <div className="flex flex-wrap items-center gap-2 border-b border-slate-100 bg-slate-50 px-4 py-2.5 text-xs">
              <Button
                size="sm"
                variant="outline"
                aria-label="Zoom in"
                onClick={() => setZoom(Math.min(4, zoom + 0.5))}
              >
                +
              </Button>
              <Button
                size="sm"
                variant="outline"
                aria-label="Zoom out"
                onClick={() => setZoom(Math.max(1, zoom - 0.5))}
              >
                -
              </Button>
              <span className="text-slate-600">
                Locality view · {points.length} permitted locations
              </span>
            </div>
            {loading ? (
              <div className="p-6">
                <Skeleton className="h-64 w-full rounded-xl" />
              </div>
            ) : (
              <div className="overflow-auto bg-slate-50">
                <svg
                  role="img"
                  aria-label="Generalized household locality map"
                  viewBox="0 0 800 360"
                  style={{ width: `${100 * zoom}%`, minWidth: 320 }}
                >
                  <defs>
                    <pattern id="map-grid" width="50" height="40" patternUnits="userSpaceOnUse">
                      <path d="M 50 0 L 0 0 0 40" fill="none" stroke="#cbd5e1" />
                    </pattern>
                  </defs>
                  <rect width="800" height="360" fill="url(#map-grid)" />
                  <text x="15" y="20" fill="#475569">
                    N
                  </text>
                  <text x="600" y="345" fill="#475569">
                    Generalized coordinates
                  </text>
                  {points.map((p, i) => {
                    const x = 40 + ((p.approxLongitude - minLng) / (maxLng - minLng)) * 720;
                    const y = 320 - ((p.approxLatitude - minLat) / (maxLat - minLat)) * 280;
                    return (
                      <g key={p.id || i}>
                        <circle cx={x} cy={y} r="10" fill="#651717" stroke="white" strokeWidth="3">
                          <title>{p.title || p.district}: approximate locality</title>
                        </circle>
                        <text x={x + 13} y={y + 4} fontSize="13" fill="#1e293b">
                          {p.title || `${p.district} (${p.totalHouseholds})`}
                        </text>
                      </g>
                    );
                  })}
                </svg>
              </div>
            )}
          </Card>

          {!loading && !points.length && (
            <EmptyState
              icon={MapPin}
              title="No locations are shared with you"
              description="Public aggregates require at least three consenting households."
            />
          )}

          {points.length > 0 && (
            <ul aria-label="Permitted household localities" className="grid gap-3 md:grid-cols-2">
              {points.map((p, i) => (
                <Card key={p.id || i}>
                  <CardContent className="break-words py-3 text-sm">
                    <strong className="break-words text-slate-900">{p.title || p.district}</strong>
                    <p className="text-xs text-slate-600">
                      {p.municipality} · {p.district} ·{' '}
                      {p.precision === 'LOCALITY'
                        ? 'Approximate locality'
                        : `${p.totalHouseholds} households`}
                    </p>
                  </CardContent>
                </Card>
              ))}
            </ul>
          )}
        </div>
      )}

      {activeTab === 'mine' && accessToken && !isLoading && (
        <div role="tabpanel" id="panel-mine" aria-labelledby="tab-mine" className="max-w-3xl">
          <Card>
            <CardHeader>
              <CardTitle>Your household locality</CardTitle>
            </CardHeader>
            <CardContent>
              {mineReadFor !== (user?.id ?? null) ? (
                loading ? (
                  <Skeleton className="h-40 w-full rounded-xl" />
                ) : (
                  <ErrorState
                    title="Your household record is not here"
                    message="It could not be read, so nothing can be changed yet."
                    onRetry={() => void load()}
                  />
                )
              ) : (
              <form
                className="space-y-4"
                onSubmit={(e) => {
                  e.preventDefault();
                  void action(async () => {
                    await request('/mine', 'PUT', {
                      ...form,
                      latitude: Number(form.latitude),
                      longitude: Number(form.longitude),
                    });
                    setNotice(
                      form.mapConsent
                        ? 'Submitted for independent location review.'
                        : 'Map consent withdrawn; coordinates removed.',
                    );
                  });
                }}
              >
                {mine && (
                  <div className="flex flex-wrap items-center gap-2 text-sm">
                    <span>Review status:</span>
                    <Badge variant="neutral">{formatEnumLabel(mine.status)}</Badge>
                    {mine.review_reason && (
                      <span className="text-slate-600">· {mine.review_reason}</span>
                    )}
                  </div>
                )}
                <div className="grid gap-3 md:grid-cols-3">
                  {(['title', 'district', 'municipality'] as const).map((field) => (
                    <Field
                      key={field}
                      htmlFor={`mine-${field}`}
                      label={
                        field === 'title'
                          ? 'Household title'
                          : field === 'district'
                          ? 'District'
                          : 'Municipality'
                      }
                      required
                    >
                      <Input
                        id={`mine-${field}`}
                        required
                        maxLength={field === 'title' ? 150 : 100}
                        value={form[field]}
                        onChange={(e) => setForm({ ...form, [field]: e.target.value })}
                      />
                    </Field>
                  ))}
                </div>
                <div className="grid gap-3 md:grid-cols-3">
                  <Field label="Locality latitude" htmlFor="mine-lat">
                    <Input
                      id="mine-lat"
                      type="number"
                      step="any"
                      min="-90"
                      max="90"
                      required={form.mapConsent}
                      value={form.latitude}
                      onChange={(e) => setForm({ ...form, latitude: e.target.value })}
                    />
                  </Field>
                  <Field label="Locality longitude" htmlFor="mine-lng">
                    <Input
                      id="mine-lng"
                      type="number"
                      step="any"
                      min="-180"
                      max="180"
                      required={form.mapConsent}
                      value={form.longitude}
                      onChange={(e) => setForm({ ...form, longitude: e.target.value })}
                    />
                  </Field>
                  <Field label="Location audience" htmlFor="mine-visibility">
                    <Select
                      id="mine-visibility"
                      value={form.visibility}
                      onChange={(e) => setForm({ ...form, visibility: e.target.value })}
                    >
                      {[
                        'PRIVATE',
                        'IMMEDIATE_FAMILY',
                        'BRANCH',
                        'VERIFIED_COMMUNITY',
                        'PUBLIC_AGGREGATE',
                      ].map((v) => (
                        <option key={v} value={v}>
                          {formatEnumLabel(v)}
                        </option>
                      ))}
                    </Select>
                  </Field>
                </div>
                <p className="text-xs text-slate-600">
                  Coordinates are rounded to 0.1° before saving. A linked adult profile and
                  independent administrator review are required. Profile privacy remains in effect.
                </p>
                <label className="flex min-h-[44px] items-start gap-2 py-1 text-sm text-slate-700 sm:min-h-0 sm:py-0">
                  <input
                    type="checkbox"
                    checked={form.mapConsent}
                    onChange={(e) => setForm({ ...form, mapConsent: e.target.checked })}
                    className="mt-1"
                  />
                  <span>I consent to showing my generalized locality to the selected audience.</span>
                </label>
                <label className="flex min-h-[44px] items-start gap-2 py-1 text-sm text-slate-700 sm:min-h-0 sm:py-0">
                  <input
                    type="checkbox"
                    checked={form.protectedLocation}
                    onChange={(e) => setForm({ ...form, protectedLocation: e.target.checked })}
                    className="mt-1"
                  />
                  <span>Keep this location protected and hidden from map viewers.</span>
                </label>
                <div className="flex flex-wrap gap-2">
                  <Button variant="primary" size="sm" type="submit" disabled={busy}>
                    Save household locality
                  </Button>
                  {mine && (
                    <Button
                      variant="danger"
                      size="sm"
                      disabled={busy}
                      onClick={async () => {
                        const answer = await ask({
                          title: 'Withdraw your map consent?',
                          message:
                            'Your saved locality and approximate coordinates will be removed from the household map.',
                          confirmLabel: 'Yes, withdraw',
                          danger: true,
                        });
                        if (answer === null) return;
                        void action(async () => {
                          await request('/mine', 'DELETE');
                          setNotice('Map consent withdrawn; coordinates removed.');
                        });
                      }}
                    >
                      Withdraw map consent
                    </Button>
                  )}
                </div>
              </form>
              )}
            </CardContent>
          </Card>
        </div>
      )}

      {activeTab === 'queue' && accessToken && !isLoading && (
        <div role="tabpanel" id="panel-queue" aria-labelledby="tab-queue" className="space-y-3">
          {!queue.length ? (
            <EmptyState
              icon={MapPin}
              title="No locations waiting for review"
              description="Submitted household localities needing independent approval will appear here."
            />
          ) : (
            queue.map((row) => (
              <Card key={row.id}>
                <CardContent>
                  <article aria-label={row.title} className="space-y-3">
                    <div>
                      <strong className="text-slate-900">{row.title}</strong>
                      <p className="text-xs text-slate-600">
                        {row.municipality}, {row.district} · {formatEnumLabel(row.visibility)}
                      </p>
                    </div>
                    {row.owner_user_id === user?.id ? (
                      <p className="text-xs text-slate-600">
                        Your proposal requires independent review.
                      </p>
                    ) : (
                      <form
                        className="flex flex-wrap items-end gap-3"
                        onSubmit={(e) => {
                          e.preventDefault();
                          const f = new FormData(e.currentTarget);
                          void action(async () => {
                            await request(`/households/${row.id}/review`, 'POST', {
                              version: row.version,
                              decision: f.get('decision'),
                              reason: f.get('reason'),
                            });
                            setNotice('Location review recorded.');
                          });
                        }}
                      >
                        <Field label="Review reason" htmlFor={`loc-reason-${row.id}`} required className="w-full sm:w-auto">
                          <Input
                            id={`loc-reason-${row.id}`}
                            name="reason"
                            required
                            maxLength={1000}
                          />
                        </Field>
                        <Field label="Decision" htmlFor={`loc-decision-${row.id}`} className="w-full sm:w-auto">
                          <Select
                            id={`loc-decision-${row.id}`}
                            name="decision"
                            aria-label="Location decision"
                          >
                            <option value="APPROVE">Approve</option>
                            <option value="REJECT">Reject</option>
                          </Select>
                        </Field>
                        <Button variant="primary" size="sm" type="submit" disabled={busy}>
                          Record location review
                        </Button>
                      </form>
                    )}
                  </article>
                </CardContent>
              </Card>
            ))
          )}
        </div>
      )}
    </PageContainer>
  );
}
