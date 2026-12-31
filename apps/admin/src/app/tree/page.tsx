'use client';

import React, { useState, useEffect, useRef, Suspense } from 'react';
import { useSearchParams } from 'next/navigation';
import Link from 'next/link';
import { Minus, Plus, RotateCcw, Search, X } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel, formatGeneration } from '../../lib/format';
import {
  Button,
  EmptyState,
  ErrorState,
  IdWithCopy,
  Input,
  PageContainer,
  PageHeader,
  Skeleton,
} from '../../components/ui';
import { TreeNodeDto, LivingStatus, PersonSearchItemDto } from '@kashyap/contracts';

function TreeCanvasContent() {
  const searchParams = useSearchParams();
  const focusId = searchParams.get('focus');
  const { accessToken, isLoading: sessionLoading } = useAuth();
  const token = accessToken;

  const [rootPersonId, setRootPersonId] = useState<string>(focusId || '');
  const [treeData, setTreeData] = useState<TreeNodeDto | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const [searchQuery, setSearchQuery] = useState('');
  const [searchResults, setSearchResults] = useState<PersonSearchItemDto[]>([]);

  const [scale, setScale] = useState(1);
  const [position, setPosition] = useState({ x: 0, y: 0 });
  const [isDragging, setIsDragging] = useState(false);
  const [dragStart, setDragStart] = useState({ x: 0, y: 0 });

  const [selectedNode, setSelectedNode] = useState<TreeNodeDto | null>(null);
  const [reloadTick, setReloadTick] = useState(0);
  const searchSeqRef = useRef(0);

  useEffect(() => {
    return () => {
      searchSeqRef.current += 1;
    };
  }, []);

  useEffect(() => {
    if (focusId) {
      setRootPersonId(focusId);
    }
  }, [focusId]);

  useEffect(() => {
    if (!rootPersonId) {
      setTreeData(null);
      setSelectedNode(null);
      setLoading(false);
      return;
    }
    if (sessionLoading || !token) return;
    let active = true;
    setLoading(true);
    setError(null);
    ApiClient.getTree(rootPersonId, 3, 3, token || undefined)
      .then((data) => {
        if (!active) return;
        setTreeData(data);
        setSelectedNode(data);
      })
      .catch((err: unknown) => {
        if (!active) return;
        setError(err instanceof Error ? err.message : 'Failed to load family tree');
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [rootPersonId, token, sessionLoading, reloadTick]);

  const handleSearch = async (q: string) => {
    setSearchQuery(q);
    const seq = ++searchSeqRef.current;
    if (q.trim().length >= 2) {
      if (!token) return;
      try {
        const res = await ApiClient.searchPersons({ query: q.trim(), limit: 6 }, token || undefined);
        if (searchSeqRef.current !== seq) return;
        setSearchResults(res.items);
      } catch {
        if (searchSeqRef.current !== seq) return;
        setSearchResults([]);
      }
    } else {
      setSearchResults([]);
    }
  };

  const handleMouseDown = (e: React.MouseEvent) => {
    setIsDragging(true);
    setDragStart({ x: e.clientX - position.x, y: e.clientY - position.y });
  };

  const handleMouseMove = (e: React.MouseEvent) => {
    if (!isDragging) return;
    setPosition({
      x: e.clientX - dragStart.x,
      y: e.clientY - dragStart.y,
    });
  };

  const handleMouseUp = () => setIsDragging(false);

  const handleTouchStart = (e: React.TouchEvent) => {
    if (e.touches.length !== 1) return;
    if ((e.target as HTMLElement).closest('button, a')) return;
    const t = e.touches[0];
    setIsDragging(true);
    setDragStart({ x: t.clientX - position.x, y: t.clientY - position.y });
  };

  const handleTouchMove = (e: React.TouchEvent) => {
    if (!isDragging || e.touches.length !== 1) return;
    const t = e.touches[0];
    setPosition({
      x: t.clientX - dragStart.x,
      y: t.clientY - dragStart.y,
    });
  };

  const handleTouchEnd = () => setIsDragging(false);

  const renderNode = (node: TreeNodeDto, renderAncestors = true) => {
    const isSelected = selectedNode?.id === node.id;
    return (
      <div key={node.id} className="flex flex-col items-center">
        {renderAncestors && node.ancestors && node.ancestors.length > 0 && (
          <div className="mb-2 flex flex-col items-center">
            <div className="relative flex items-end gap-8 pb-4">
              {node.ancestors.length > 1 && (
                <div className="absolute bottom-0 left-[15%] right-[15%] h-0.5 bg-gold-300" />
              )}
              {node.ancestors.map((ancestor) => (
                <div key={ancestor.id} className="relative flex flex-col items-center">
                  {renderNode(ancestor, true)}
                  <div className="absolute -bottom-4 h-4 w-0.5 bg-gold-300" />
                </div>
              ))}
            </div>
            <div className="h-6 w-0.5 bg-gold-500" />
            <span className="mb-1 rounded-full bg-gold-100 px-2 py-0.5 text-[10px] font-semibold text-gold-900">
              Ancestor
            </span>
          </div>
        )}

        <button
          type="button"
          onClick={(e) => {
            e.stopPropagation();
            setSelectedNode(node);
          }}
          className={`flex min-w-[168px] max-w-[210px] cursor-pointer flex-col items-center rounded-xl border-2 px-4 py-3 text-center shadow-sm transition-all motion-reduce:transition-none focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-maroon-600 ${
            isSelected
              ? 'border-maroon-600 bg-maroon-50 shadow-md ring-2 ring-maroon-200'
              : 'border-slate-300 bg-white hover:border-maroon-300 hover:shadow'
          }`}
        >
          <div className="mb-1 flex items-center gap-1.5">
            <span
              className={`h-2.5 w-2.5 rounded-full ${
                node.livingStatus === LivingStatus.LIVING ? 'bg-green-600' : 'bg-slate-400'
              }`}
              aria-hidden="true"
            />
            <span className="text-[11px] font-semibold text-slate-600">
              {node.generation ? formatGeneration(node.generation) : 'Generation unknown'}
            </span>
          </div>

          <p lang="ne" className="w-full break-words text-center text-sm font-bold leading-tight text-slate-900">
            {node.nameNepali}
          </p>
          {node.nameEnglish && (
            <p className="mt-0.5 w-full break-words text-center text-[11px] text-slate-500">
              {node.nameEnglish}
            </p>
          )}

          {node.spouses && node.spouses.length > 0 && (
            <div className="mt-2 w-full break-words border-t border-slate-100 pt-1 text-center text-[11px] text-slate-600">
              Spouse: <span lang="ne">{node.spouses.map((s) => s.nameNepali).join(', ')}</span>
            </div>
          )}
        </button>

        {node.children && node.children.length > 0 && (
          <div className="flex flex-col items-center">
            <div className="h-6 w-0.5 bg-slate-300" />
            <div className="relative flex items-start gap-8 pt-4">
              {node.children.length > 1 && (
                <div className="absolute left-[15%] right-[15%] top-0 h-0.5 bg-slate-300" />
              )}
              {node.children.map((child) => (
                <div key={child.id} className="relative flex flex-col items-center">
                  <div className="absolute -top-4 h-4 w-0.5 bg-slate-300" />
                  {renderNode(child, false)}
                </div>
              ))}
            </div>
          </div>
        )}
      </div>
    );
  };

  return (
    <PageContainer className="flex min-h-[calc(100vh-140px)] flex-col gap-4 space-y-0">
      <PageHeader
        eyebrow="Family records"
        title="Interactive tree canvas"
        description="Search for a person to explore their ancestors and descendants."
        actions={
          <div className="relative w-full sm:w-72">
            <Search
              className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400"
              aria-hidden="true"
            />
            <Input
              type="search"
              aria-label="Search focus person"
              placeholder="Search focus person..."
              value={searchQuery}
              onChange={(e) => void handleSearch(e.target.value)}
              className="pl-9 text-sm"
            />
            {searchResults.length > 0 && (
              <div
                data-testid="tree-search-results"
                className="absolute left-0 right-0 top-full z-30 mt-1 max-h-60 divide-y overflow-y-auto rounded-lg border border-slate-200 bg-white shadow-lg"
              >
                {searchResults.map((r) => (
                  <button
                    key={r.id}
                    type="button"
                    onClick={() => {
                      setRootPersonId(r.id);
                      setSearchResults([]);
                      setSearchQuery('');
                    }}
                    className="block min-h-[44px] w-full break-words p-2.5 text-left text-xs hover:bg-slate-50"
                  >
                    <div lang="ne" className="font-bold text-slate-900">
                      {r.primaryNameNepali}
                    </div>
                    <div className="text-[11px] text-slate-600">
                      {r.primaryNameEnglish ? `${r.primaryNameEnglish} · ` : ''}
                      {r.branchName || 'Unavailable'} ·{' '}
                      {r.generation ? formatGeneration(r.generation) : 'Generation unknown'}
                    </div>
                  </button>
                ))}
              </div>
            )}
          </div>
        }
      />

      <div className="relative flex flex-1 flex-col gap-4 lg:flex-row">
        <div className="flex flex-1 flex-col gap-2">
          {/* Legend — separate bar on phones so it never covers the tree */}
          <div className="flex flex-wrap items-center gap-3 rounded-lg border border-slate-200 bg-white px-3 py-2 text-[11px] font-medium text-slate-700 shadow-sm sm:hidden">
            <span className="inline-flex items-center gap-1.5">
              <span className="h-2.5 w-2.5 rounded-full bg-green-600" aria-hidden="true" />
              Living
            </span>
            <span className="inline-flex items-center gap-1.5">
              <span className="h-2.5 w-2.5 rounded-full bg-slate-400" aria-hidden="true" />
              Deceased
            </span>
            <span className="inline-flex items-center gap-1.5">
              <span className="h-2.5 w-2.5 rounded border-2 border-maroon-600 bg-maroon-50" aria-hidden="true" />
              Selected
            </span>
            <span className="inline-flex items-center gap-1.5">
              <span className="h-0.5 w-3 bg-gold-500" aria-hidden="true" />
              Ancestor line
            </span>
          </div>

          <div
            onMouseDown={handleMouseDown}
            onMouseMove={handleMouseMove}
            onMouseUp={handleMouseUp}
            onMouseLeave={handleMouseUp}
            onTouchStart={handleTouchStart}
            onTouchMove={handleTouchMove}
            onTouchEnd={handleTouchEnd}
            onTouchCancel={handleTouchEnd}
            className="relative flex min-h-[380px] flex-1 cursor-grab select-none items-center justify-center overflow-hidden rounded-2xl border border-slate-200 bg-slate-100/70 touch-none active:cursor-grabbing sm:min-h-[520px] lg:min-h-[620px]"
          >
            {/* Legend overlay on tablet/desktop */}
            <div className="pointer-events-none absolute left-3 top-3 z-20 hidden flex-wrap items-center gap-3 rounded-lg border border-slate-200 bg-white/95 px-3 py-1.5 text-[11px] font-medium text-slate-700 shadow-sm sm:flex">
              <span className="inline-flex items-center gap-1.5">
                <span className="h-2.5 w-2.5 rounded-full bg-green-600" aria-hidden="true" />
                Living
              </span>
              <span className="inline-flex items-center gap-1.5">
                <span className="h-2.5 w-2.5 rounded-full bg-slate-400" aria-hidden="true" />
                Deceased
              </span>
              <span className="inline-flex items-center gap-1.5">
                <span className="h-2.5 w-2.5 rounded border-2 border-maroon-600 bg-maroon-50" aria-hidden="true" />
                Selected
              </span>
              <span className="inline-flex items-center gap-1.5">
                <span className="h-0.5 w-3 bg-gold-500" aria-hidden="true" />
                Ancestor line
              </span>
            </div>

            {/* Canvas zoom controls overlay on tablet/desktop */}
            <div
              className="absolute bottom-3 right-3 z-20 hidden items-center gap-1 rounded-xl border border-slate-200 bg-white/95 p-1 shadow-sm sm:flex"
              onMouseDown={(e) => e.stopPropagation()}
            >
              <Button
                size="sm"
                variant="ghost"
                aria-label="Zoom out"
                onClick={() => setScale((s) => Math.max(0.4, s - 0.15))}
                className="h-9 w-9 p-0"
              >
                <Minus className="h-4 w-4" aria-hidden="true" />
              </Button>
              <span className="w-12 text-center font-mono text-xs font-medium text-slate-700">
                {Math.round(scale * 100)}%
              </span>
              <Button
                size="sm"
                variant="ghost"
                aria-label="Zoom in"
                onClick={() => setScale((s) => Math.min(2.0, s + 0.15))}
                className="h-9 w-9 p-0"
              >
                <Plus className="h-4 w-4" aria-hidden="true" />
              </Button>
              <Button
                size="sm"
                variant="secondary"
                aria-label="Reset view"
                onClick={() => {
                  setScale(1);
                  setPosition({ x: 0, y: 0 });
                }}
              >
                <RotateCcw className="h-3.5 w-3.5" aria-hidden="true" />
                <span>Reset</span>
              </Button>
            </div>

            {!rootPersonId ? (
              <div className="max-w-md p-6" onMouseDown={(e) => e.stopPropagation()}>
                <EmptyState
                  icon={Search}
                  title="Search for a person to view their tree"
                  description="Type a Nepali or English name in the search box above, or open a tree link from any person profile."
                />
              </div>
            ) : loading ? (
              <div className="flex flex-col items-center gap-3 p-8">
                <Skeleton className="h-20 w-44 rounded-xl" />
                <div className="flex gap-4">
                  <Skeleton className="h-20 w-40 rounded-xl" />
                  <Skeleton className="h-20 w-40 rounded-xl" />
                </div>
                <p className="text-xs text-slate-500">Loading family tree...</p>
              </div>
            ) : error ? (
              <div className="max-w-md p-6" onMouseDown={(e) => e.stopPropagation()}>
                <ErrorState
                  title="Tree could not load"
                  message={error}
                  onRetry={() => setReloadTick((n) => n + 1)}
                />
              </div>
            ) : treeData ? (
              <div
                style={{
                  transform: `translate(${position.x}px, ${position.y}px) scale(${scale})`,
                  transformOrigin: 'center center',
                  transition: isDragging ? 'none' : 'transform 0.1s ease-out',
                }}
                className="inline-block p-8 sm:p-16"
              >
                {renderNode(treeData)}
              </div>
            ) : null}
          </div>

          {/* Mobile zoom bar below canvas so it never covers nodes */}
          <div className="flex flex-wrap items-center justify-center gap-1 rounded-xl border border-slate-200 bg-white p-1.5 shadow-sm sm:hidden">
            <Button
              size="sm"
              variant="ghost"
              aria-label="Zoom out"
              onClick={() => setScale((s) => Math.max(0.4, s - 0.15))}
              className="h-11 w-11 p-0"
            >
              <Minus className="h-4 w-4" aria-hidden="true" />
            </Button>
            <span className="w-12 text-center font-mono text-xs font-medium text-slate-700">
              {Math.round(scale * 100)}%
            </span>
            <Button
              size="sm"
              variant="ghost"
              aria-label="Zoom in"
              onClick={() => setScale((s) => Math.min(2.0, s + 0.15))}
              className="h-11 w-11 p-0"
            >
              <Plus className="h-4 w-4" aria-hidden="true" />
            </Button>
            <Button
              size="sm"
              variant="secondary"
              aria-label="Reset view"
              onClick={() => {
                setScale(1);
                setPosition({ x: 0, y: 0 });
              }}
            >
              <RotateCcw className="h-3.5 w-3.5" aria-hidden="true" />
              <span>Reset</span>
            </Button>
          </div>
        </div>

        {selectedNode && (
          <aside className="flex w-full flex-col justify-between overflow-y-auto rounded-2xl border border-slate-200 bg-white p-5 shadow-sm lg:w-80">
            <div className="space-y-4">
              <div className="flex items-center justify-between border-b border-slate-100 pb-3">
                <span className="text-xs font-bold uppercase tracking-wider text-slate-500">
                  Summary
                </span>
                <button
                  type="button"
                  aria-label="Close summary"
                  onClick={() => setSelectedNode(null)}
                  className="inline-flex h-11 w-11 items-center justify-center rounded-lg text-slate-400 hover:bg-slate-100 hover:text-slate-700 sm:h-9 sm:w-9"
                >
                  <X className="h-4 w-4" aria-hidden="true" />
                </button>
              </div>

              <div className="space-y-1">
                <h3 lang="ne" className="break-words text-lg font-bold text-slate-900">
                  {selectedNode.nameNepali}
                </h3>
                {selectedNode.nameEnglish && (
                  <p className="break-words text-sm text-slate-600">{selectedNode.nameEnglish}</p>
                )}
                <IdWithCopy id={selectedNode.id} label="ID" className="pt-1" />
              </div>

              <div className="grid grid-cols-2 gap-3 text-xs">
                <div className="rounded-lg bg-slate-50 p-3">
                  <span className="text-slate-500">Generation</span>
                  <p className="mt-0.5 font-semibold text-slate-900">
                    {selectedNode.generation ? formatGeneration(selectedNode.generation) : 'Unknown'}
                  </p>
                </div>
                <div className="rounded-lg bg-slate-50 p-3">
                  <span className="text-slate-500">Status</span>
                  <p className="mt-0.5 font-semibold text-slate-900">
                    {formatEnumLabel(selectedNode.livingStatus)}
                  </p>
                </div>
              </div>

              <div className="grid grid-cols-3 gap-2 text-center text-xs">
                <div className="rounded-lg border border-slate-100 bg-slate-50 p-2">
                  <p className="text-slate-500">Ancestors</p>
                  <p className="font-bold text-slate-900">{selectedNode.ancestors?.length ?? 0}</p>
                </div>
                <div className="rounded-lg border border-slate-100 bg-slate-50 p-2">
                  <p className="text-slate-500">Spouses</p>
                  <p className="font-bold text-slate-900">{selectedNode.spouses?.length ?? 0}</p>
                </div>
                <div className="rounded-lg border border-slate-100 bg-slate-50 p-2">
                  <p className="text-slate-500">Children</p>
                  <p className="font-bold text-slate-900">{selectedNode.children?.length ?? 0}</p>
                </div>
              </div>

              <div className="space-y-3 border-t border-slate-100 pt-3 text-xs">
                <span className="block text-[11px] font-bold uppercase tracking-wide text-slate-600">
                  Relatives
                </span>
                {selectedNode.ancestors && selectedNode.ancestors.length > 0 && (
                  <div>
                    <span className="text-[11px] text-slate-500">Ancestors:</span>
                    <div className="mt-1 flex flex-wrap gap-1.5">
                      {selectedNode.ancestors.map((a) => (
                        <button
                          key={a.id}
                          type="button"
                          lang="ne"
                          onClick={() => setRootPersonId(a.id)}
                          className="min-h-[44px] break-words rounded border border-amber-200 bg-amber-50 px-3 py-1.5 text-left text-xs font-medium text-amber-900 hover:bg-amber-100 sm:min-h-0 sm:px-2 sm:py-1 sm:text-[11px]"
                        >
                          {a.nameNepali}
                        </button>
                      ))}
                    </div>
                  </div>
                )}
                {selectedNode.spouses && selectedNode.spouses.length > 0 && (
                  <div>
                    <span className="text-[11px] text-slate-500">Spouses:</span>
                    <div className="mt-1 flex flex-wrap gap-1.5">
                      {selectedNode.spouses.map((s) => (
                        <button
                          key={s.id}
                          type="button"
                          lang="ne"
                          onClick={() => setRootPersonId(s.id)}
                          className="min-h-[44px] break-words rounded border border-maroon-200 bg-maroon-50 px-3 py-1.5 text-left text-xs font-medium text-maroon-800 hover:bg-maroon-100 sm:min-h-0 sm:px-2 sm:py-1 sm:text-[11px]"
                        >
                          {s.nameNepali}
                        </button>
                      ))}
                    </div>
                  </div>
                )}
                {selectedNode.children && selectedNode.children.length > 0 && (
                  <div>
                    <span className="text-[11px] text-slate-500">Children:</span>
                    <div className="mt-1 flex flex-wrap gap-1.5">
                      {selectedNode.children.map((c) => (
                        <button
                          key={c.id}
                          type="button"
                          lang="ne"
                          onClick={() => setRootPersonId(c.id)}
                          className="min-h-[44px] break-words rounded border border-blue-200 bg-blue-50 px-3 py-1.5 text-left text-xs font-medium text-blue-800 hover:bg-blue-100 sm:min-h-0 sm:px-2 sm:py-1 sm:text-[11px]"
                        >
                          {c.nameNepali}
                        </button>
                      ))}
                    </div>
                  </div>
                )}
              </div>
            </div>

            <div className="mt-4 space-y-2 border-t border-slate-100 pt-4">
              <Button
                variant="outline"
                size="sm"
                className="w-full"
                onClick={() => setRootPersonId(selectedNode.id)}
              >
                Center here
              </Button>
              <Link
                href={`/people/${selectedNode.id}`}
                className="flex min-h-[44px] w-full items-center justify-center rounded-lg bg-maroon-700 py-2 text-center text-xs font-semibold text-white hover:bg-maroon-800 sm:min-h-[38px]"
              >
                View profile
              </Link>
            </div>
          </aside>
        )}
      </div>
    </PageContainer>
  );
}

export default function TreePage() {
  return (
    <Suspense
      fallback={
        <PageContainer>
          <Skeleton className="h-10 w-64" />
          <Skeleton className="h-[520px] w-full rounded-2xl" />
        </PageContainer>
      }
    >
      <TreeCanvasContent />
    </Suspense>
  );
}
