'use client';

import React, { useState, useEffect, Suspense } from 'react';
import { useSearchParams } from 'next/navigation';
import Link from 'next/link';
import { X } from 'lucide-react';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel } from '../../lib/format';
import { Button, Input, PageHeader } from '../../components/ui';
import { TreeNodeDto, LivingStatus, PersonSearchItemDto } from '@kashyap/contracts';

function TreeCanvasContent() {
  const searchParams = useSearchParams();
  const focusId = searchParams.get('focus');
  const { accessToken } = useAuth();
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

  useEffect(() => {
    async function initRoot() {
      if (!rootPersonId) {
        try {
          const res = await ApiClient.searchPersons({ limit: 1 }, token || undefined);
          if (res.items.length > 0) {
            setRootPersonId(res.items[0].id);
          }
        } catch (e) {
          console.error(e);
        }
      }
    }
    void initRoot();
  }, [rootPersonId, token]);

  useEffect(() => {
    if (!rootPersonId) return;
    setLoading(true);
    setError(null);
    ApiClient.getTree(rootPersonId, 3, 3, token || undefined)
      .then((data) => {
        setTreeData(data);
        setSelectedNode(data);
      })
      .catch((err: unknown) =>
        setError(err instanceof Error ? err.message : 'Failed to load family tree'),
      )
      .finally(() => setLoading(false));
  }, [rootPersonId, token]);

  const handleSearch = async (q: string) => {
    setSearchQuery(q);
    if (q.trim().length >= 2) {
      const res = await ApiClient.searchPersons({ query: q.trim(), limit: 5 }, token || undefined);
      setSearchResults(res.items);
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

        <div
          onClick={(e) => {
            e.stopPropagation();
            setSelectedNode(node);
          }}
          className={`flex min-w-[160px] max-w-[200px] cursor-pointer flex-col items-center rounded-xl border-2 px-4 py-3 shadow-sm transition-all ${
            isSelected
              ? 'scale-105 border-maroon-600 bg-maroon-50 shadow-md'
              : 'border-slate-300 bg-white hover:border-maroon-300 hover:shadow'
          }`}
        >
          <div className="mb-1 flex items-center gap-1.5">
            <span
              className={`h-2 w-2 rounded-full ${
                node.livingStatus === LivingStatus.LIVING ? 'bg-green-600' : 'bg-slate-400'
              }`}
            />
            <span className="text-[10px] font-bold text-slate-500">
              {node.generation ? `G${node.generation}` : 'G?'}
            </span>
          </div>

          <p lang="ne" className="text-center text-sm font-bold leading-tight text-slate-900">
            {node.nameNepali}
          </p>
          {node.nameEnglish && (
            <p className="w-full truncate text-center text-[11px] text-slate-500">
              {node.nameEnglish}
            </p>
          )}

          {node.spouses && node.spouses.length > 0 && (
            <div className="mt-2 w-full border-t border-slate-100 pt-1 text-center text-[10px] text-slate-600">
              Spouse: <span lang="ne">{node.spouses.map((s) => s.nameNepali).join(', ')}</span>
            </div>
          )}
        </div>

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
    <div className="flex min-h-[calc(100vh-140px)] flex-col gap-4">
      <PageHeader
        eyebrow="Family records"
        title="Interactive Tree Canvas"
        description="Explore ancestors and descendants with zoom, pan, and branch navigation."
        actions={
          <div className="flex flex-wrap items-center gap-2">
            <div className="relative w-56 sm:w-64">
              <Input
                type="text"
                aria-label="Search focus person"
                placeholder="Search focus person..."
                value={searchQuery}
                onChange={(e) => void handleSearch(e.target.value)}
                className="py-1.5 text-xs"
              />
              {searchResults.length > 0 && (
                <div className="absolute left-0 right-0 top-full z-30 mt-1 max-h-48 divide-y overflow-y-auto rounded-lg border border-slate-200 bg-white shadow-lg">
                  {searchResults.map((r) => (
                    <button
                      key={r.id}
                      type="button"
                      onClick={() => {
                        setRootPersonId(r.id);
                        setSearchResults([]);
                        setSearchQuery('');
                      }}
                      className="block w-full p-2 text-left text-xs hover:bg-slate-50"
                    >
                      <div lang="ne" className="font-bold text-slate-800">
                        {r.primaryNameNepali}
                      </div>
                      <div className="text-[10px] text-slate-500">
                        {r.branchName || '—'} · {r.generation ? `G${r.generation}` : ''}
                      </div>
                    </button>
                  ))}
                </div>
              )}
            </div>

            <div className="flex items-center gap-1.5">
              <Button
                size="sm"
                variant="outline"
                aria-label="Zoom out"
                onClick={() => setScale((s) => Math.max(0.4, s - 0.15))}
              >
                -
              </Button>
              <span className="w-11 text-center font-mono text-xs text-slate-600">
                {Math.round(scale * 100)}%
              </span>
              <Button
                size="sm"
                variant="outline"
                aria-label="Zoom in"
                onClick={() => setScale((s) => Math.min(2.0, s + 0.15))}
              >
                +
              </Button>
              <Button
                size="sm"
                variant="secondary"
                onClick={() => {
                  setScale(1);
                  setPosition({ x: 0, y: 0 });
                }}
              >
                Reset
              </Button>
            </div>
          </div>
        }
      />

      <div className="relative flex flex-1 flex-col gap-4 overflow-hidden lg:flex-row">
        <div
          onMouseDown={handleMouseDown}
          onMouseMove={handleMouseMove}
          onMouseUp={handleMouseUp}
          onMouseLeave={handleMouseUp}
          className="relative flex min-h-[360px] flex-1 cursor-grab select-none items-center justify-center overflow-hidden rounded-2xl border border-slate-200 bg-slate-100/70 active:cursor-grabbing"
        >
          {loading ? (
            <div className="text-sm text-slate-500">Loading tree...</div>
          ) : error ? (
            <div className="text-sm text-red-700">{error}</div>
          ) : treeData ? (
            <div
              style={{
                transform: `translate(${position.x}px, ${position.y}px) scale(${scale})`,
                transformOrigin: 'center center',
                transition: isDragging ? 'none' : 'transform 0.1s ease-out',
              }}
              className="inline-block p-16"
            >
              {renderNode(treeData)}
            </div>
          ) : (
            <div className="text-sm text-slate-500">No person selected.</div>
          )}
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
                  className="rounded p-1 text-slate-400 hover:bg-slate-100 hover:text-slate-700"
                >
                  <X className="h-4 w-4" aria-hidden="true" />
                </button>
              </div>

              <div>
                <h3 lang="ne" className="text-lg font-bold text-slate-900">
                  {selectedNode.nameNepali}
                </h3>
                {selectedNode.nameEnglish && (
                  <p className="text-xs text-slate-500">{selectedNode.nameEnglish}</p>
                )}
              </div>

              <div className="grid grid-cols-2 gap-3 text-xs">
                <div className="rounded-lg bg-slate-50 p-2.5">
                  <span className="text-slate-500">Generation</span>
                  <p className="font-bold text-slate-800">
                    {selectedNode.generation ? `G${selectedNode.generation}` : '—'}
                  </p>
                </div>
                <div className="rounded-lg bg-slate-50 p-2.5">
                  <span className="text-slate-500">Status</span>
                  <p className="font-bold text-slate-800">
                    {formatEnumLabel(selectedNode.livingStatus)}
                  </p>
                </div>
              </div>

              <div className="text-xs">
                <span className="text-slate-500">Children: </span>
                <span className="font-semibold text-slate-800">
                  {selectedNode.children ? selectedNode.children.length : 0}
                </span>
              </div>

              <div className="space-y-2 border-t border-slate-100 pt-3 text-xs">
                <span className="block text-[11px] font-bold text-slate-600">Relatives:</span>
                {selectedNode.ancestors && selectedNode.ancestors.length > 0 && (
                  <div>
                    <span className="text-[10px] text-slate-500">Ancestors:</span>
                    <div className="mt-1 flex flex-wrap gap-1">
                      {selectedNode.ancestors.map((a) => (
                        <button
                          key={a.id}
                          type="button"
                          lang="ne"
                          onClick={() => setRootPersonId(a.id)}
                          className="rounded border border-amber-200 bg-amber-50 px-2 py-0.5 text-[10px] font-medium text-amber-900 hover:bg-amber-100"
                        >
                          {a.nameNepali}
                        </button>
                      ))}
                    </div>
                  </div>
                )}
                {selectedNode.spouses && selectedNode.spouses.length > 0 && (
                  <div>
                    <span className="text-[10px] text-slate-500">Spouses:</span>
                    <div className="mt-1 flex flex-wrap gap-1">
                      {selectedNode.spouses.map((s) => (
                        <button
                          key={s.id}
                          type="button"
                          lang="ne"
                          onClick={() => setRootPersonId(s.id)}
                          className="rounded border border-maroon-200 bg-maroon-50 px-2 py-0.5 text-[10px] font-medium text-maroon-800 hover:bg-maroon-100"
                        >
                          {s.nameNepali}
                        </button>
                      ))}
                    </div>
                  </div>
                )}
                {selectedNode.children && selectedNode.children.length > 0 && (
                  <div>
                    <span className="text-[10px] text-slate-500">Children:</span>
                    <div className="mt-1 flex flex-wrap gap-1">
                      {selectedNode.children.map((c) => (
                        <button
                          key={c.id}
                          type="button"
                          lang="ne"
                          onClick={() => setRootPersonId(c.id)}
                          className="rounded border border-blue-200 bg-blue-50 px-2 py-0.5 text-[10px] font-medium text-blue-800 hover:bg-blue-100"
                        >
                          {c.nameNepali}
                        </button>
                      ))}
                    </div>
                  </div>
                )}
              </div>
            </div>

            <div className="space-y-2 border-t border-slate-100 pt-4">
              <Button
                variant="outline"
                size="sm"
                className="w-full"
                onClick={() => setRootPersonId(selectedNode.id)}
              >
                Center Here
              </Button>
              <Link
                href={`/people/${selectedNode.id}`}
                className="block w-full rounded-lg bg-maroon-700 py-2 text-center text-xs font-semibold text-white hover:bg-maroon-800"
              >
                View Profile
              </Link>
            </div>
          </aside>
        )}
      </div>
    </div>
  );
}

export default function TreePage() {
  return (
    <Suspense fallback={<div className="p-8 text-sm text-slate-500">Loading tree...</div>}>
      <TreeCanvasContent />
    </Suspense>
  );
}
