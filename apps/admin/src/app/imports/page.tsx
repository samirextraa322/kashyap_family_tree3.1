'use client';

import { FormEvent, useCallback, useEffect, useMemo, useRef, useState } from 'react';
import Link from 'next/link';
import {
  CheckCircle2,
  Download,
  FileSpreadsheet,
  RotateCcw,
  Send,
  ShieldCheck,
  Upload,
} from 'lucide-react';
import {
  GenealogyImportBatch,
  GenealogyImportDetail,
  GenealogyImportDuplicateMatch,
  GenealogyImportMatchDecisionValue,
  GenealogyImportPromotionResult,
  GenealogyImportPromotionState,
  GenealogyImportPromotionStatus,
  GenealogyImportRollbackResult,
  GenealogyImportRun,
  Role,
} from '@kashyap/contracts';
import { useAuth } from '../../context/auth-context';
import { ApiClient, ApiError } from '../../lib/api-client';
import { formatDateTimeNepal } from '../../lib/format';
import { useAsk } from '../../components/confirm';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
  Dialog,
  EmptyState,
  ErrorState,
  Field,
  FilePicker,
  Input,
  PageContainer,
  PageHeader,
  Select,
  Skeleton,
  Tabs,
  Textarea,
  type BadgeVariant,
} from '../../components/ui';
import {
  buildImportPayload,
  buildPreviewFromPayload,
  buildTemplateCsv,
  formatImportTitle,
  formatSummaryLine,
  parseFamilyCsv,
  TEMPLATE_FILENAME,
  type ParsedFamilySpreadsheet,
} from './csv';
import {
  describeIssue,
  describeRollbackBlockers,
  isSwitchOffError,
  plainImportError,
} from './issues';
import { FamilyPreview } from './FamilyPreview';
import { plainError } from '../../lib/plain-error';

type Page = { items: GenealogyImportBatch[]; nextAfter: string | null };
type Runs = { items: GenealogyImportRun[]; nextBefore: number | null };
type DuplicatesResponse = { batchId: string; sourceHash: string; items: GenealogyImportDuplicateMatch[] };
type Branch = { id: string; nameEnglish: string; nameNepali?: string };
type DraftDecision = { decision: GenealogyImportMatchDecisionValue; targetPersonId: string | null };

const STATE_BADGE: Record<GenealogyImportPromotionState, { label: string; variant: BadgeVariant }> = {
  NOT_STARTED: { label: 'Ready to send', variant: 'info' },
  STEWARD_REVIEWED: { label: 'Waiting for approval', variant: 'warning' },
  APPROVED: { label: 'Approved — ready to add', variant: 'info' },
  PROMOTED: { label: 'Added to tree', variant: 'success' },
  ROLLED_BACK: { label: 'Undone', variant: 'neutral' },
};

function downloadCsv(filename: string, contents: string) {
  const blob = new Blob([contents], { type: 'text/csv;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = filename;
  document.body.appendChild(link);
  link.click();
  document.body.removeChild(link);
  URL.revokeObjectURL(url);
}

function actorLabel(actorId: string | null | undefined, currentUserId: string | undefined): string {
  if (!actorId) return 'Not yet';
  if (currentUserId && actorId === currentUserId) return 'You';
  return 'Another admin';
}

function checkRunLabel(
  latestRun: GenealogyImportRun | undefined,
  promotion: GenealogyImportPromotionStatus | null,
): { label: string; variant: BadgeVariant } {
  if (!latestRun) return { label: 'Not checked yet', variant: 'neutral' };
  if (!latestRun.report.validationPassed) return { label: 'Problems found', variant: 'warning' };
  if (!promotion) return { label: 'Ready', variant: 'success' };
  return STATE_BADGE[promotion.state];
}

function formatBirthSummary(row: {
  birthDateBs?: string | null;
  birthYearBs?: number | null;
  birthDateAd?: string | null;
  birthYearAd?: number | null;
}): string {
  if (row.birthDateBs) return `${row.birthDateBs} BS`;
  if (row.birthYearBs) return `${row.birthYearBs} BS`;
  if (row.birthDateAd) return `${row.birthDateAd} AD`;
  if (row.birthYearAd) return `${row.birthYearAd} AD`;
  return 'Not recorded';
}

export default function ImportsPage() {
  const { accessToken, user, isLoading } = useAuth();
  const ask = useAsk();
  const tokenRef = useRef(accessToken);
  const epoch = useRef(0);
  const listEpoch = useRef(0);
  tokenRef.current = accessToken;

  const isSuperAdmin = Boolean(user?.roles.includes(Role.SUPER_ADMIN));
  const isBranchAdmin = Boolean(user?.roles.includes(Role.BRANCH_ADMIN));
  const permitted = isSuperAdmin || isBranchAdmin;
  const valid = (token: string, e: number) => tokenRef.current === token && epoch.current === e;
  const validList = (token: string, e: number) => tokenRef.current === token && listEpoch.current === e;

  const [branches, setBranches] = useState<Branch[]>([]);
  const [catalog, setCatalog] = useState<Page>({ items: [], nextAfter: null });
  const [detail, setDetail] = useState<GenealogyImportDetail | null>(null);
  const [erasedBatchId, setErasedBatchId] = useState<string | null>(null);
  const [runs, setRuns] = useState<Runs>({ items: [], nextBefore: null });
  const [duplicates, setDuplicates] = useState<GenealogyImportDuplicateMatch[]>([]);
  const [draftDecisions, setDraftDecisions] = useState<Record<string, DraftDecision>>({});
  const [promotion, setPromotion] = useState<GenealogyImportPromotionStatus | null>(null);
  const [switchOff, setSwitchOff] = useState(false);

  const [busy, setBusy] = useState(false);
  const [checkingSheet, setCheckingSheet] = useState(false);
  const [error, setError] = useState('');
  const [blockerLines, setBlockerLines] = useState<string[]>([]);
  const [notice, setNotice] = useState<{ type: 'success' | 'info' | 'warning'; text: string } | null>(null);

  // Upload drawer state
  const [uploadOpen, setUploadOpen] = useState(false);
  const [uploadTab, setUploadTab] = useState<'csv' | 'json'>('csv');
  const [selectedBranchId, setSelectedBranchId] = useState('');
  const [datasetTitle, setDatasetTitle] = useState('');
  const [sourceDescription, setSourceDescription] = useState('');
  const [csvFileName, setCsvFileName] = useState('');
  const [parsedSheet, setParsedSheet] = useState<ParsedFamilySpreadsheet | null>(null);
  const [skippedRows, setSkippedRows] = useState<Set<number>>(new Set());
  const [livingConsentConfirmed, setLivingConsentConfirmed] = useState(false);

  // Advanced JSON tab
  const [sourceJson, setSourceJson] = useState('');
  const [sourceJsonFileName, setSourceJsonFileName] = useState('');

  // Erase confirmation
  const [eraseReason, setEraseReason] = useState('');
  const [eraseConfirmed, setEraseConfirmed] = useState(false);

  const requestKey = useRef<string | null>(null);

  const branchName = useCallback(
    (branchId: string) => {
      const found = branches.find((b) => b.id === branchId);
      return found ? found.nameEnglish : 'Selected branch';
    },
    [branches],
  );

  const loadBatches = useCallback(() => {
    if (!accessToken || !permitted) return;
    const e = ++listEpoch.current;
    const token = accessToken;
    setBusy(true);
    setError('');
    setBlockerLines([]);
    ApiClient.genealogyImports<Page>('', token)
      .then((c) => {
        if (validList(token, e)) setCatalog(c);
      })
      .catch((x: unknown) => {
        if (validList(token, e)) setError(plainImportError(x, 'Unable to load imports.'));
      })
      .finally(() => {
        if (validList(token, e)) setBusy(false);
      });
  }, [accessToken, permitted]); // eslint-disable-line react-hooks/exhaustive-deps

  const loadDuplicates = useCallback(
    async (batchId: string, token: string, e: number) => {
      try {
        const res = await ApiClient.genealogyImports<DuplicatesResponse>(
          `/${encodeURIComponent(batchId)}/duplicates`,
          token,
        );
        if (!valid(token, e)) return;
        setDuplicates(res.items);
        const draft: Record<string, DraftDecision> = {};
        for (const item of res.items) {
          if (item.decision) {
            draft[item.sourceId] = {
              decision: item.decision,
              targetPersonId: item.selectedTargetPersonId,
            };
          }
        }
        setDraftDecisions(draft);
      } catch {
        if (valid(token, e)) {
          setDuplicates([]);
          setDraftDecisions({});
        }
      }
    },
    [], // eslint-disable-line react-hooks/exhaustive-deps
  );

  const loadPromotionStatus = useCallback(
    async (batchId: string, token: string, e: number) => {
      try {
        const status = await ApiClient.genealogyImports<GenealogyImportPromotionStatus>(
          `/${encodeURIComponent(batchId)}/promotion`,
          token,
        );
        if (valid(token, e)) {
          setPromotion(status);
          setSwitchOff(false);
        }
      } catch (x: unknown) {
        if (!valid(token, e)) return;
        const status = x instanceof ApiError ? x.status : undefined;
        const msg = plainError(x, '');
        if (isSwitchOffError(status, msg)) {
          setPromotion(null);
          setSwitchOff(true);
        } else {
          setPromotion(null);
        }
      }
    },
    [], // eslint-disable-line react-hooks/exhaustive-deps
  );

  const select = useCallback(
    async (id: string) => {
      if (!accessToken) return;
      const token = accessToken;
      const e = ++epoch.current;
      setDetail(null);
      setErasedBatchId(null);
      setRuns({ items: [], nextBefore: null });
      setDuplicates([]);
      setDraftDecisions({});
      setPromotion(null);
      setEraseReason('');
      setEraseConfirmed(false);
      setError('');
      setBlockerLines([]);
      setNotice(null);
      requestKey.current = null;
      setBusy(true);
      try {
        let erased = false;
        const [d, r] = await Promise.all([
          ApiClient.genealogyImports<GenealogyImportDetail>(`/${encodeURIComponent(id)}`, token).catch(
            (x: unknown) => {
              if (
                x instanceof ApiError &&
                x.status === 409 &&
                x.message.toLowerCase().includes('erased')
              ) {
                erased = true;
                return null;
              }
              throw x;
            },
          ),
          ApiClient.genealogyImports<Runs>(`/${encodeURIComponent(id)}/runs`, token),
        ]);
        if (!valid(token, e)) return;
        setRuns(r);
        if (erased || !d) {
          setDetail(null);
          setErasedBatchId(id);
          return;
        }
        setDetail(d);
        await Promise.all([
          loadPromotionStatus(id, token, e),
          loadDuplicates(id, token, e),
        ]);
      } catch (x: unknown) {
        if (valid(token, e)) {
          setError(plainImportError(x, 'Unable to load this import.'));
        }
      } finally {
        if (valid(token, e)) setBusy(false);
      }
    },
    [accessToken, loadPromotionStatus, loadDuplicates], // eslint-disable-line react-hooks/exhaustive-deps
  );

  useEffect(() => {
    if (!accessToken || !permitted) return;
    ApiClient.listBranches()
      .then((list) => {
        setBranches(list);
        setSelectedBranchId((prev) => prev || list[0]?.id || '');
      })
      .catch(() => setBranches([]));
  }, [accessToken, permitted]);

  useEffect(() => {
    setCatalog({ items: [], nextAfter: null });
    setDetail(null);
    setErasedBatchId(null);
    setRuns({ items: [], nextBefore: null });
    setDuplicates([]);
    setDraftDecisions({});
    setPromotion(null);
    setSwitchOff(false);
    setError('');
    setBlockerLines([]);
    setNotice(null);
    if (!accessToken || !permitted) return;
    const params =
      typeof window !== 'undefined' ? new URLSearchParams(window.location.search) : null;
    const requestedBatch = params?.get('batch');
    loadBatches();
    if (requestedBatch) {
      void select(requestedBatch);
    }
  }, [accessToken, permitted]); // eslint-disable-line react-hooks/exhaustive-deps

  function resetUploadForm() {
    setCsvFileName('');
    setParsedSheet(null);
    setSkippedRows(new Set());
    setLivingConsentConfirmed(false);
    setDatasetTitle('');
    setSourceDescription('');
    setSourceJson('');
    setSourceJsonFileName('');
    setError('');
  }

  async function handleCsvSelect(file?: File) {
    if (!file) return;
    setError('');
    setParsedSheet(null);
    setSkippedRows(new Set());
    setCheckingSheet(true);
    setCsvFileName(file.name);
    try {
      if (file.size > 8 * 1024 * 1024) {
        setError('This file is larger than 8 MB. Save it as a plain CSV and try again.');
        return;
      }
      const text = await file.text();
      const parsed = parseFamilyCsv(text);
      setParsedSheet(parsed);
      if (!datasetTitle) {
        const base = file.name.replace(/\.csv$/i, '').replace(/[_-]+/g, ' ').trim();
        setDatasetTitle(base || 'Family import');
      }
      if (!sourceDescription) {
        setSourceDescription(`Spreadsheet import from ${file.name}`);
      }
    } catch {
      setError('Could not read this file. Make sure it is a UTF-8 CSV spreadsheet.');
    } finally {
      setCheckingSheet(false);
    }
  }

  async function handleJsonSelect(file?: File) {
    if (!file) return;
    if (file.size > 8 * 1024 * 1024) {
      setError('This JSON file is larger than 8 MB.');
      return;
    }
    try {
      const text = await file.text();
      setSourceJson(text);
      setSourceJsonFileName(file.name);
      setError('');
    } catch {
      setError('Could not read the selected JSON file.');
    }
  }

  function toggleSkipRow(rowNumber: number) {
    setSkippedRows((prev) => {
      const next = new Set(prev);
      if (next.has(rowNumber)) next.delete(rowNumber);
      else next.add(rowNumber);
      return next;
    });
  }

  const activeRows = useMemo(
    () => (parsedSheet ? parsedSheet.rows.filter((r) => !skippedRows.has(r.rowNumber)) : []),
    [parsedSheet, skippedRows],
  );
  const needsConsent = activeRows.some((r) => r.livingStatus !== 'DECEASED');
  const csvErrors = parsedSheet ? parsedSheet.problems.filter((p) => p.kind === 'error') : [];
  const csvWarnings = parsedSheet ? parsedSheet.problems.filter((p) => p.kind === 'warning') : [];

  async function stageFromCsv(event: FormEvent) {
    event.preventDefault();
    if (!accessToken || !parsedSheet) return;
    if (csvErrors.length > 0) {
      setError('Fix the spreadsheet problems listed above before uploading.');
      return;
    }
    if (!selectedBranchId) {
      setError('Choose which branch this family belongs to.');
      return;
    }
    if (needsConsent && !livingConsentConfirmed) {
      setError('Confirm that you have permission to include living people before uploading.');
      return;
    }
    const token = accessToken;
    const e = ++epoch.current;
    setBusy(true);
    setError('');
    setBlockerLines([]);
    setNotice(null);

    let done = false;
    try {
      const payload = buildImportPayload(parsedSheet, {
        datasetKey: datasetTitle || 'FAMILY_IMPORT',
        branchId: selectedBranchId,
        sourceDescription: sourceDescription || `Spreadsheet import from ${csvFileName || 'upload'}`,
        livingConsentConfirmed,
        skipRows: skippedRows,
      });

      const batch = await ApiClient.genealogyImports<GenealogyImportBatch>(
        '',
        token,
        'POST',
        payload,
      );
      done = true;
      await ApiClient.genealogyImports<GenealogyImportRun>(
        `/${encodeURIComponent(batch.id)}/dry-runs`,
        token,
        'POST',
        {
          sourceHash: batch.sourceHash,
          requestKey: crypto.randomUUID(),
          reason: 'Automatic check after spreadsheet upload',
        },
      );

      const [c, d, r] = await Promise.all([
        ApiClient.genealogyImports<Page>('', token),
        ApiClient.genealogyImports<GenealogyImportDetail>(`/${encodeURIComponent(batch.id)}`, token),
        ApiClient.genealogyImports<Runs>(`/${encodeURIComponent(batch.id)}/runs`, token),
      ]);
      if (!valid(token, e)) return;
      setCatalog(c);
      setDetail(d);
      setRuns(r);
      setUploadOpen(false);
      resetUploadForm();
      await Promise.all([
        loadPromotionStatus(batch.id, token, e),
        loadDuplicates(batch.id, token, e),
      ]);
      setNotice({
        type: r.items[0]?.report.validationPassed ? 'success' : 'warning',
        text: r.items[0]?.report.validationPassed
          ? 'Spreadsheet uploaded as one batch and passed every check.'
          : 'Spreadsheet uploaded as one batch. Review the items below before sending.',
      });
    } catch (x: unknown) {
      if (!valid(token, e)) return;
      if (done) {
        setUploadOpen(false);
        resetUploadForm();
        setNotice({ type: 'warning', text: 'Uploaded. The check did not finish or could not be read. Reload the page and open the batch.' });
      } else setError(plainImportError(x, 'Upload failed.'));
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function stageFromJson(event: FormEvent) {
    event.preventDefault();
    if (!accessToken) return;
    const token = accessToken;
    const e = ++epoch.current;
    setBusy(true);
    setError('');
    setBlockerLines([]);
    let done = false;
    try {
      if (new TextEncoder().encode(sourceJson).length > 8 * 1024 * 1024) {
        throw new Error('This JSON file is larger than 8 MB.');
      }
      const b = await ApiClient.genealogyImports<GenealogyImportBatch>(
        '',
        token,
        'POST',
        JSON.parse(sourceJson),
      );
      done = true;
      const [c, d] = await Promise.all([
        ApiClient.genealogyImports<Page>('', token),
        ApiClient.genealogyImports<GenealogyImportDetail>(`/${encodeURIComponent(b.id)}`, token),
      ]);
      if (!valid(token, e)) return;
      setCatalog(c);
      setErasedBatchId(null);
      setDetail(d);
      setRuns({ items: d.runs, nextBefore: d.runs.length === 50 ? d.runs[49].sequence : null });
      setUploadOpen(false);
      resetUploadForm();
      setNotice({ type: 'success', text: 'Batch uploaded. Run a check to review it.' });
      await Promise.all([
        loadPromotionStatus(b.id, token, e),
        loadDuplicates(b.id, token, e),
      ]);
    } catch (x: unknown) {
      if (!valid(token, e)) return;
      if (done) {
        setUploadOpen(false);
        resetUploadForm();
        setNotice({ type: 'warning', text: 'Batch uploaded. The page could not be read again. Reload it to see the batch.' });
      } else setError(plainImportError(x, 'Upload failed.'));
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function runCheck() {
    if (!detail || !accessToken) return;
    const token = accessToken;
    const e = ++epoch.current;
    setError('');
    setBlockerLines([]);
    setNotice(null);
    setBusy(true);
    requestKey.current ??= crypto.randomUUID();
    let done = false;
    try {
      await ApiClient.genealogyImports<GenealogyImportRun>(
        `/${encodeURIComponent(detail.id)}/dry-runs`,
        token,
        'POST',
        {
          sourceHash: detail.sourceHash,
          requestKey: requestKey.current,
          reason: 'Re-checked from admin imports page',
        },
      );
      done = true;
      const r = await ApiClient.genealogyImports<Runs>(
        `/${encodeURIComponent(detail.id)}/runs`,
        token,
      );
      if (!valid(token, e)) return;
      setRuns(r);
      requestKey.current = null;
      await Promise.all([
        loadPromotionStatus(detail.id, token, e),
        loadDuplicates(detail.id, token, e),
      ]);
      setNotice({
        type: r.items[0]?.report.validationPassed ? 'success' : 'warning',
        text: r.items[0]?.report.validationPassed
          ? 'Check passed. Ready to send for approval.'
          : 'Problems were found. Read the list below.',
      });
    } catch (x: unknown) {
      if (!valid(token, e)) return;
      if (done) setNotice({ type: 'warning', text: 'The check ran. Its result could not be read. Open the batch again to see it.' });
      else setError(plainImportError(x, 'Check failed.'));
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function saveChoicesAndCheck() {
    if (!detail || !accessToken) return;
    const decisions = Object.entries(draftDecisions).map(([sourceId, d]) => ({
      sourceId,
      decision: d.decision,
      ...(d.decision === 'SAME' && d.targetPersonId ? { targetPersonId: d.targetPersonId } : {}),
    }));
    if (decisions.length === 0) {
      setError('Choose "Same person" or "Different person" for at least one row first.');
      return;
    }
    const token = accessToken;
    const e = ++epoch.current;
    setBusy(true);
    setError('');
    setBlockerLines([]);
    setNotice(null);
    let done = false;
    try {
      await ApiClient.genealogyImports(
        `/${encodeURIComponent(detail.id)}/match-decisions`,
        token,
        'POST',
        { sourceHash: detail.sourceHash, decisions },
      );
      done = true;
      await ApiClient.genealogyImports<GenealogyImportRun>(
        `/${encodeURIComponent(detail.id)}/dry-runs`,
        token,
        'POST',
        {
          sourceHash: detail.sourceHash,
          requestKey: crypto.randomUUID(),
          reason: 'Re-checked after same-or-different choices',
        },
      );
      const r = await ApiClient.genealogyImports<Runs>(
        `/${encodeURIComponent(detail.id)}/runs`,
        token,
      );
      if (!valid(token, e)) return;
      setRuns(r);
      await Promise.all([
        loadPromotionStatus(detail.id, token, e),
        loadDuplicates(detail.id, token, e),
      ]);
      setNotice({
        type: r.items[0]?.report.validationPassed ? 'success' : 'warning',
        text: r.items[0]?.report.validationPassed
          ? 'Choices saved and check passed. Ready to send for approval.'
          : 'Choices saved. Some problems still need attention below.',
      });
    } catch (x: unknown) {
      if (!valid(token, e)) return;
      if (done) setNotice({ type: 'warning', text: 'Your choices were saved. The new check could not be run or read. Open the batch again to see it.' });
      else setError(plainImportError(x, 'Could not save your choices.'));
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function sendForApproval() {
    if (!accessToken || !detail) return;
    const answer = await ask({
      title: 'Send this import for approval?',
      message: 'A different Super Admin will need to check and approve it before anyone is added to the family tree.',
      confirmLabel: 'Send for approval',
    });
    if (answer === null) return;
    const token = accessToken;
    const e = ++epoch.current;
    setBusy(true);
    setError('');
    setBlockerLines([]);
    try {
      const next = await ApiClient.genealogyImports<GenealogyImportPromotionStatus>(
        `/${encodeURIComponent(detail.id)}/promotion/review`,
        token,
        'POST',
        { sourceHash: detail.sourceHash },
      );
      if (valid(token, e)) {
        setPromotion(next);
        setNotice({ type: 'success', text: 'Sent for approval. A different Super Admin must now approve it.' });
      }
    } catch (x: unknown) {
      if (valid(token, e)) setError(plainImportError(x, 'Could not send for approval.'));
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function approveImport() {
    if (!accessToken || !detail) return;
    const answer = await ask({
      title: 'Approve this family import?',
      message: 'You are confirming you checked the preview and any same-or-different choices. Nobody is added yet — you can add everything in the next step.',
      confirmLabel: 'Approve import',
    });
    if (answer === null) return;
    const token = accessToken;
    const e = ++epoch.current;
    setBusy(true);
    setError('');
    setBlockerLines([]);
    try {
      const next = await ApiClient.genealogyImports<GenealogyImportPromotionStatus>(
        `/${encodeURIComponent(detail.id)}/promotion/approve`,
        token,
        'POST',
        { sourceHash: detail.sourceHash },
      );
      if (valid(token, e)) {
        setPromotion(next);
        setNotice({ type: 'success', text: 'Approved. You can now add everything to the family tree.' });
      }
    } catch (x: unknown) {
      if (valid(token, e)) setError(plainImportError(x, 'Could not approve this import.'));
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function promoteImport() {
    if (!accessToken || !detail) return;
    const answer = await ask({
      title: 'Add everyone to the family tree?',
      message: 'All people, parent-child links, and spouse links in this batch will be added together as private records. Nobody gets a notification. You can undo this import within 30 days if nothing else depends on it.',
      confirmLabel: 'Add to family tree',
    });
    if (answer === null) return;
    const token = accessToken;
    const e = ++epoch.current;
    setBusy(true);
    setError('');
    setBlockerLines([]);
    try {
      const result = await ApiClient.genealogyImports<GenealogyImportPromotionResult>(
        `/${encodeURIComponent(detail.id)}/promote`,
        token,
        'POST',
        { sourceHash: detail.sourceHash },
      );
      if (!valid(token, e)) return;
      await loadPromotionStatus(detail.id, token, e);
      setNotice({
        type: 'success',
        text: `Added ${result.createdPersons} ${result.createdPersons === 1 ? 'person' : 'people'}, ${result.createdParentLinks} parent-child ${result.createdParentLinks === 1 ? 'link' : 'links'}, and ${result.createdSpouseLinks ?? 0} couple ${(result.createdSpouseLinks ?? 0) === 1 ? 'link' : 'links'}. Nobody was notified.`,
      });
    } catch (x: unknown) {
      if (valid(token, e)) setError(plainImportError(x, 'Could not add this import.'));
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function undoImport() {
    if (!accessToken || !detail) return;
    const reason = await ask({
      title: 'Undo this import?',
      message: 'This archives the people added by this batch and removes its parent-child and couple links. Existing people are never touched.',
      confirmLabel: 'Undo this import',
      danger: true,
      reason: { label: 'Why are you undoing this import?', minLength: 10 },
    });
    if (reason === null) return;
    const token = accessToken;
    const e = ++epoch.current;
    setBusy(true);
    setError('');
    setBlockerLines([]);
    try {
      const result = await ApiClient.genealogyImports<GenealogyImportRollbackResult>(
        `/${encodeURIComponent(detail.id)}/rollback`,
        token,
        'POST',
        { sourceHash: detail.sourceHash, reason },
      );
      if (!valid(token, e)) return;
      await loadPromotionStatus(detail.id, token, e);
      setNotice({
        type: 'info',
        text: `Import undone: archived ${result.archivedPersons} ${result.archivedPersons === 1 ? 'person' : 'people'}, removed ${result.removedParentLinks} parent-child ${result.removedParentLinks === 1 ? 'link' : 'links'}, and removed ${result.removedSpouseLinks} couple ${result.removedSpouseLinks === 1 ? 'link' : 'links'}.`,
      });
    } catch (x: unknown) {
      if (!valid(token, e)) return;
      setError(plainImportError(x, 'Could not undo this import.'));
      if (x instanceof ApiError && x.blockers) {
        setBlockerLines(describeRollbackBlockers(x.blockers));
      }
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function erasePayload() {
    if (!detail || !accessToken || !eraseConfirmed) return;
    const token = accessToken;
    const e = ++epoch.current;
    setBusy(true);
    setError('');
    setBlockerLines([]);
    try {
      await ApiClient.genealogyImports(`/${encodeURIComponent(detail.id)}/erase-payload`, token, 'POST', {
        sourceHash: detail.sourceHash,
        reason: eraseReason,
      });
      if (valid(token, e)) {
        const erasedId = detail.id;
        setDetail(null);
        setErasedBatchId(erasedId);
        setDuplicates([]);
        setDraftDecisions({});
        setPromotion(null);
        setEraseReason('');
        setEraseConfirmed(false);
        setNotice({ type: 'info', text: 'The staged copy and reviewer notes were permanently removed. Past check summaries remain.' });
      }
    } catch (x: unknown) {
      if (valid(token, e)) setError(plainImportError(x, 'Could not remove the staged copy.'));
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function loadMore() {
    if (!accessToken || !catalog.nextAfter) return;
    const token = accessToken;
    const e = ++epoch.current;
    setBusy(true);
    setError('');
    try {
      const c = await ApiClient.genealogyImports<Page>(
        `?after=${encodeURIComponent(catalog.nextAfter)}`,
        token,
      );
      if (valid(token, e)) {
        setCatalog((old) => ({ items: [...old.items, ...c.items], nextAfter: c.nextAfter }));
      }
    } catch (x: unknown) {
      if (valid(token, e)) setError(plainImportError(x, 'Request failed.'));
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  const latestRun = runs.items[0];
  const stagedPreview = useMemo(
    () => (detail ? buildPreviewFromPayload(detail.payload) : null),
    [detail],
  );
  const otherIssues = useMemo(
    () =>
      latestRun?.report.issues.filter((i) => i.code !== 'TARGET_NAME_DUPLICATE_CANDIDATE') ?? [],
    [latestRun],
  );
  const notesCount = useMemo(
    () => detail?.payload.persons.filter((p) => Boolean(p.sourceMetadata?.lineageNotes)).length ?? 0,
    [detail],
  );
  const sameChoicesCount = useMemo(
    () => duplicates.filter((d) => d.decision === 'SAME').length,
    [duplicates],
  );
  const differentChoicesCount = useMemo(
    () => duplicates.filter((d) => d.decision === 'DIFFERENT').length,
    [duplicates],
  );
  const undecidedCount = useMemo(
    () => duplicates.filter((d) => !d.decision).length,
    [duplicates],
  );

  if (isLoading) {
    return (
      <PageContainer aria-label="Loading family imports">
        <Skeleton className="h-9 w-64" />
        <Skeleton className="h-40 w-full rounded-xl" />
      </PageContainer>
    );
  }

  if (!accessToken) {
    return (
      <PageContainer width="reading">
        <Alert variant="info">
          <Link href="/login?next=/imports" className="font-medium underline">
            Sign in
          </Link>{' '}
          to import family records from a spreadsheet.
        </Alert>
      </PageContainer>
    );
  }

  if (!permitted) {
    return (
      <PageContainer width="reading">
        <PageHeader eyebrow="Family records" title="Family spreadsheet import" />
        <Alert variant="warning">
          You do not have permission to use family imports. Ask a Super Admin or your branch&apos;s
          Branch Admin to help.
        </Alert>
      </PageContainer>
    );
  }

  const currentStatus = checkRunLabel(latestRun, promotion);
  const isSameSteward = Boolean(promotion?.stewardId && user?.id === promotion.stewardId);
  const canEditBatch = promotion?.state !== 'PROMOTED' && promotion?.state !== 'ROLLED_BACK';
  const canSendForApproval =
    permitted &&
    !switchOff &&
    Boolean(latestRun?.report.validationPassed) &&
    (!promotion || promotion.state === 'NOT_STARTED');
  const canApprove =
    isSuperAdmin && !switchOff && promotion?.state === 'STEWARD_REVIEWED' && !isSameSteward;
  const canPromote =
    isSuperAdmin && !switchOff && promotion?.state === 'APPROVED' && Boolean(promotion.promotionAllowed);
  const canRollback =
    isSuperAdmin && !switchOff && promotion?.state === 'PROMOTED';

  return (
    <PageContainer>
      <PageHeader
        eyebrow="Family records"
        title="Import a family from a spreadsheet"
        description="Upload up to 2,000 people as one batch — BS birth dates, husband/wife links, and reviewer notes included. Two different people must check and approve before anyone is added."
        actions={
          isSuperAdmin ? (
            <div className="flex flex-wrap gap-2">
              <Button
                type="button"
                variant="outline"
                size="sm"
                onClick={() => downloadCsv(TEMPLATE_FILENAME, buildTemplateCsv())}
              >
                <Download className="h-4 w-4" aria-hidden="true" />
                Download template
              </Button>
              <Button
                type="button"
                variant="primary"
                size="sm"
                onClick={() => {
                  resetUploadForm();
                  setUploadTab('csv');
                  setUploadOpen(true);
                }}
              >
                <Upload className="h-4 w-4" aria-hidden="true" />
                Upload spreadsheet
              </Button>
            </div>
          ) : undefined
        }
      />

      {switchOff && (
        <Alert variant="warning">
          <strong>Adding to the live family tree is currently turned off.</strong> You can still
          upload spreadsheets, run checks, and inspect the family preview safely. An administrator
          must turn on the import switch before anyone can be sent for approval or added.
        </Alert>
      )}

      {notice && <Alert variant={notice.type}>{notice.text}</Alert>}

      {error && !uploadOpen && (
        blockerLines.length > 0 ? (
          <Alert variant="error">
            <p className="font-semibold">{error}</p>
            <ul className="mt-1.5 list-disc space-y-1 pl-5">
              {blockerLines.map((line) => (
                <li key={line}>{line}</li>
              ))}
            </ul>
          </Alert>
        ) : (
          <ErrorState
            title="Could not complete that action"
            message={error}
            onRetry={loadBatches}
          />
        )
      )}

      {/* Short plain guide beside the template */}
      <Card>
        <CardHeader className="pb-2">
          <CardTitle className="flex items-center gap-2 text-base">
            <FileSpreadsheet className="h-4 w-4 text-maroon-700" aria-hidden="true" />
            How to prepare your spreadsheet
          </CardTitle>
          <CardDescription>
            Opens cleanly in Excel or Google Sheets with Nepali text preserved.
          </CardDescription>
        </CardHeader>
        <CardContent className="grid grid-cols-1 gap-3 text-sm text-slate-700 sm:grid-cols-3">
          <div className="rounded-xl bg-[#FAF8F5] p-3">
            <p className="font-semibold text-slate-900">1. Fill in rows</p>
            <p className="mt-1 text-xs leading-relaxed text-slate-600">
              Up to 2,000 people in one file. BS birth year (e.g. 2040) or full BS date (2040-05-12)
              is saved as given — never converted. Leave blank if unknown.
            </p>
          </div>
          <div className="rounded-xl bg-[#FAF8F5] p-3">
            <p className="font-semibold text-slate-900">2. Link families by row</p>
            <p className="mt-1 text-xs leading-relaxed text-slate-600">
              Put row numbers in Father&apos;s row, Mother&apos;s row, and Husband/wife&apos;s row.
              Notes stay with the batch for reviewers only.
            </p>
          </div>
          <div className="rounded-xl bg-[#FAF8F5] p-3">
            <p className="font-semibold text-slate-900">3. Two people approve</p>
            <p className="mt-1 text-xs leading-relaxed text-slate-600">
              A Branch Admin or Super Admin checks and sends; a different Super Admin approves and
              adds everyone together. Their relatives can find them; phone, address and birth date stay private. Nobody is notified.
            </p>
          </div>
        </CardContent>
      </Card>

      {/* Saved batches (scoped to own branch for Branch Admins) */}
      {busy && catalog.items.length === 0 ? (
        <div className="space-y-3" aria-label="Loading import batches">
          <Skeleton className="h-16 w-full rounded-xl" />
          <Skeleton className="h-16 w-full rounded-xl" />
        </div>
      ) : catalog.items.length === 0 ? (
        detail ? null : (
          <EmptyState
            icon={FileSpreadsheet}
            title="No family imports yet"
            description={
              isSuperAdmin
                ? 'Download the spreadsheet template above, enter a family, and upload the CSV to check it safely.'
                : 'No import batches are waiting for your branch yet.'
            }
            action={
              isSuperAdmin ? (
                <Button
                  type="button"
                  variant="primary"
                  size="sm"
                  onClick={() => {
                    resetUploadForm();
                    setUploadTab('csv');
                    setUploadOpen(true);
                  }}
                >
                  <Upload className="h-4 w-4" aria-hidden="true" />
                  Upload spreadsheet
                </Button>
              ) : undefined
            }
          />
        )
      ) : (
        <div className="space-y-2.5" aria-label="Saved import batches">
          {catalog.items.map((b) => (
            <button
              key={b.id}
              type="button"
              disabled={busy}
              onClick={() => void select(b.id)}
              className={`flex min-h-[44px] w-full flex-wrap items-center justify-between gap-2 rounded-[20px] px-4 py-3.5 text-left text-sm shadow-warm transition disabled:opacity-50 ${
                detail?.id === b.id
                  ? 'bg-[#F9ECED] ring-1 ring-inset ring-[#E7C2C8]'
                  : 'bg-white hover:bg-[#FAF8F5]'
              }`}
            >
              <div className="min-w-0">
                <p className="break-words font-semibold text-slate-900">{formatImportTitle(b.datasetKey)}</p>
                <p className="break-words text-xs text-slate-500">
                  {branchName(b.branchId)} · {formatDateTimeNepal(b.createdAt)}
                </p>
              </div>
              <span className="flex flex-wrap items-center gap-2 text-xs text-slate-600">
                <Badge variant="neutral">{b.persons} people</Badge>
                <Badge variant="neutral">{b.parentLinks} links</Badge>
              </span>
            </button>
          ))}
          {catalog.nextAfter && (
            <Button disabled={busy} variant="outline" size="sm" onClick={() => void loadMore()}>
              Load more imports
            </Button>
          )}
        </div>
      )}

      {/* Selected batch details */}
      {!detail && erasedBatchId && (
        <div className="space-y-4">
          <Alert variant="warning" role="alert">
            Source payload erased. Retained check reports remain available below.
          </Alert>
          {runs.items.length > 0 && (
            <Card>
              <CardHeader>
                <CardTitle className="text-base">
                  {formatImportTitle(catalog.items.find((b) => b.id === erasedBatchId)?.datasetKey)}
                </CardTitle>
                <CardDescription>Retained check history</CardDescription>
              </CardHeader>
              <CardContent>
                <section aria-label="Import reports" className="space-y-2">
                  <ul className="space-y-2 text-xs text-slate-700">
                    {runs.items.map((run) => (
                      <li key={run.id} className="rounded-xl bg-[#FAF8F5] p-3">
                        <div className="flex flex-wrap items-center justify-between gap-2">
                          <span className="font-medium text-slate-900">
                            Run #{run.sequence} · {formatDateTimeNepal(run.createdAt)}
                          </span>
                          <Badge variant={run.report.validationPassed ? 'success' : 'warning'}>
                            {run.report.validationPassed ? 'Passed' : 'Problems found'}
                          </Badge>
                        </div>
                        <p className="mt-1 text-slate-600">{run.reason}</p>
                        {run.report.issues.length > 0 && (
                          <ul className="mt-1.5 list-disc space-y-0.5 pl-5 text-slate-600">
                            {run.report.issues.map((issue, idx) => (
                              <li key={`${issue.sourceId}-${issue.code}-${idx}`}>
                                {describeIssue(issue)}
                              </li>
                            ))}
                          </ul>
                        )}
                      </li>
                    ))}
                  </ul>
                </section>
              </CardContent>
            </Card>
          )}
        </div>
      )}

      {detail && stagedPreview && (
        <div className="space-y-5">
          <Card>
            <CardHeader>
              <div className="flex flex-wrap items-start justify-between gap-3">
                <div className="min-w-0">
                  <CardTitle className="break-words">{formatImportTitle(detail.datasetKey)}</CardTitle>
                  <CardDescription className="mt-1">
                    {formatSummaryLine(
                      stagedPreview.peopleCount,
                      stagedPreview.coupleCount,
                      stagedPreview.generationCount,
                    )}{' '}
                    · {branchName(detail.branchId)}
                  </CardDescription>
                </div>
                <Badge variant={currentStatus.variant}>{currentStatus.label}</Badge>
              </div>
            </CardHeader>
            <CardContent className="space-y-5 text-sm">
              <p className="break-words text-slate-700">{detail.sourceDescription}</p>

              {/* Step-by-step history showing who did each step and when */}
              <div className="rounded-xl bg-[#FAF8F5] p-4">
                <h3 className="mb-3 text-xs font-semibold uppercase tracking-wide text-slate-600">
                  Progress and approvals
                </h3>
                <ol className="space-y-2 text-xs sm:text-sm">
                  <TimelineRow
                    done
                    label="Uploaded"
                    who={actorLabel(detail.createdBy, user?.id)}
                    when={formatDateTimeNepal(detail.createdAt)}
                  />
                  <TimelineRow
                    done={Boolean(latestRun)}
                    label={
                      !latestRun
                        ? 'Checked'
                        : latestRun.report.validationPassed
                          ? 'Checked — passed'
                          : 'Checked — problems found'
                    }
                    who={latestRun ? actorLabel(latestRun.actorId, user?.id) : undefined}
                    when={latestRun ? formatDateTimeNepal(latestRun.createdAt) : undefined}
                  />
                  <TimelineRow
                    done={Boolean(promotion?.stewardAt)}
                    label="Sent for approval"
                    who={promotion?.stewardAt ? actorLabel(promotion.stewardId, user?.id) : undefined}
                    when={promotion?.stewardAt ? formatDateTimeNepal(promotion.stewardAt) : undefined}
                  />
                  <TimelineRow
                    done={Boolean(promotion?.approvedAt)}
                    label="Approved"
                    who={promotion?.approvedAt ? actorLabel(promotion.approverId, user?.id) : undefined}
                    when={promotion?.approvedAt ? formatDateTimeNepal(promotion.approvedAt) : undefined}
                  />
                  <TimelineRow
                    done={Boolean(promotion?.promotedAt)}
                    label="Added to family tree"
                    when={promotion?.promotedAt ? formatDateTimeNepal(promotion.promotedAt) : undefined}
                    note={
                      promotion?.promotedAt && promotion.rollbackDeadline && promotion.state === 'PROMOTED'
                        ? `Can be undone until ${formatDateTimeNepal(promotion.rollbackDeadline)}`
                        : undefined
                    }
                  />
                  {promotion?.rolledBackAt && (
                    <TimelineRow
                      done
                      label="Undone"
                      when={formatDateTimeNepal(promotion.rolledBackAt)}
                    />
                  )}
                </ol>
              </div>

              {/* What the approver should look at when waiting for approval */}
              {promotion?.state === 'STEWARD_REVIEWED' && (
                <div
                  className="rounded-xl border border-amber-200 bg-amber-50/70 p-4"
                  aria-label="What to check before approving"
                >
                  <h3 className="text-sm font-semibold text-amber-950">
                    Waiting for approval — what to check
                  </h3>
                  <dl className="mt-2.5 grid grid-cols-2 gap-2.5 text-xs sm:grid-cols-3">
                    <div className="rounded-lg bg-white p-2.5">
                      <dt className="text-slate-500">New people to add</dt>
                      <dd className="mt-0.5 text-base font-semibold text-slate-900">
                        {latestRun ? latestRun.report.unmappedPersons : detail.persons}
                      </dd>
                    </div>
                    <div className="rounded-lg bg-white p-2.5">
                      <dt className="text-slate-500">Matched as same person</dt>
                      <dd className="mt-0.5 text-base font-semibold text-slate-900">
                        {sameChoicesCount}
                      </dd>
                    </div>
                    <div className="rounded-lg bg-white p-2.5">
                      <dt className="text-slate-500">Marked different</dt>
                      <dd className="mt-0.5 text-base font-semibold text-slate-900">
                        {differentChoicesCount}
                      </dd>
                    </div>
                    <div className="rounded-lg bg-white p-2.5">
                      <dt className="text-slate-500">Parent-child links</dt>
                      <dd className="mt-0.5 text-base font-semibold text-slate-900">
                        {detail.parentLinks}
                      </dd>
                    </div>
                    <div className="rounded-lg bg-white p-2.5">
                      <dt className="text-slate-500">Husband/wife links</dt>
                      <dd className="mt-0.5 text-base font-semibold text-slate-900">
                        {detail.payload.unions?.length ?? 0}
                      </dd>
                    </div>
                    <div className="rounded-lg bg-white p-2.5">
                      <dt className="text-slate-500">Reviewer notes (private)</dt>
                      <dd className="mt-0.5 text-base font-semibold text-slate-900">
                        {notesCount}
                      </dd>
                    </div>
                  </dl>
                  <p className="mt-2.5 text-xs text-amber-900">
                    Sent by {actorLabel(promotion.stewardId, user?.id)} on{' '}
                    {promotion.stewardAt ? formatDateTimeNepal(promotion.stewardAt) : ''}. Their
                    relatives can find the people added, and nobody receives a notification. Living
                    people under 18 or without a birth year are shown to close family only.
                  </p>
                </div>
              )}

              {/* Action bar */}
              <div className="flex flex-wrap items-center gap-2">
                {canEditBatch && (
                  <Button
                    type="button"
                    variant="outline"
                    size="sm"
                    disabled={busy}
                    onClick={() => void runCheck()}
                  >
                    <CheckCircle2 className="h-4 w-4" aria-hidden="true" />
                    {latestRun ? 'Check again' : 'Check spreadsheet'}
                  </Button>
                )}

                {canSendForApproval && (
                  <Button
                    type="button"
                    variant="primary"
                    size="sm"
                    disabled={busy}
                    onClick={() => void sendForApproval()}
                  >
                    <Send className="h-4 w-4" aria-hidden="true" />
                    Send for approval
                  </Button>
                )}

                {canApprove && (
                  <Button
                    type="button"
                    variant="primary"
                    size="sm"
                    disabled={busy}
                    onClick={() => void approveImport()}
                  >
                    <ShieldCheck className="h-4 w-4" aria-hidden="true" />
                    Approve import
                  </Button>
                )}

                {canPromote && (
                  <Button
                    type="button"
                    variant="primary"
                    size="sm"
                    disabled={busy}
                    onClick={() => void promoteImport()}
                  >
                    <Upload className="h-4 w-4" aria-hidden="true" />
                    Add to family tree
                  </Button>
                )}

                {canRollback && (
                  <Button
                    type="button"
                    variant="danger"
                    size="sm"
                    disabled={busy}
                    onClick={() => void undoImport()}
                  >
                    <RotateCcw className="h-4 w-4" aria-hidden="true" />
                    Undo this import
                  </Button>
                )}
              </div>

              {!switchOff && promotion?.state === 'STEWARD_REVIEWED' && isSameSteward && (
                <Alert variant="info">
                  You sent this import for approval. A different Super Admin must sign in and
                  approve it before anyone can be added.
                </Alert>
              )}

              {/* Added / Undone state callout */}
              {promotion?.state === 'PROMOTED' && (
                <Alert variant="success">
                  <strong>Added to the family tree.</strong> Nobody was notified and every new
                  record stays private.{' '}
                  {promotion.rollbackDeadline && (
                    <>You can undo this import until {formatDateTimeNepal(promotion.rollbackDeadline)} if nothing later depends on it.</>
                  )}
                </Alert>
              )}

              {promotion?.state === 'ROLLED_BACK' && (
                <Alert variant="info">
                  <strong>This import was undone.</strong> People added by this batch were archived
                  and its parent-child and couple links were removed. Existing people were not
                  touched.
                </Alert>
              )}

              {/* Possible same person — side-by-side comparison and decision */}
              {duplicates.length > 0 && (
                <div className="space-y-3 rounded-xl border border-amber-200 bg-amber-50/50 p-3.5 sm:p-4" aria-label="Possible same person">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div>
                      <h3 className="text-sm font-semibold text-amber-950">
                        Possible same person ({duplicates.length})
                      </h3>
                      <p className="mt-0.5 text-xs text-amber-900">
                        {undecidedCount > 0
                          ? `Choose "Same person" or "Different person" for ${undecidedCount === 1 ? 'this row' : `all ${undecidedCount} undecided rows`} before sending.`
                          : 'Every match has a decision recorded.'}
                      </p>
                    </div>
                    {canEditBatch && (
                      <Button
                        type="button"
                        variant="primary"
                        size="sm"
                        disabled={busy || Object.keys(draftDecisions).length === 0}
                        onClick={() => void saveChoicesAndCheck()}
                      >
                        Save choices &amp; check
                      </Button>
                    )}
                  </div>

                  <div className="space-y-3">
                    {duplicates.map((item) => {
                      const draft = draftDecisions[item.sourceId];
                      return (
                        <div
                          key={item.sourceId}
                          className="rounded-lg border border-amber-200 bg-white p-3 text-xs"
                        >
                          <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                            {/* Source row */}
                            <div className="min-w-0 rounded-xl bg-[#FAF8F5] p-2.5">
                              <p className="text-[11px] font-semibold uppercase tracking-wide text-slate-500">
                                In your spreadsheet · {item.sourceId}
                              </p>
                              <p className="mt-1 break-words text-sm font-semibold text-slate-900">
                                {item.sourceRow.nameNepali}
                              </p>
                              {item.sourceRow.nameEnglish && (
                                <p className="break-words text-slate-600">{item.sourceRow.nameEnglish}</p>
                              )}
                              <dl className="mt-1.5 space-y-0.5 text-slate-600">
                                <div>Born: {formatBirthSummary(item.sourceRow)}</div>
                                <div>
                                  Status:{' '}
                                  {item.sourceRow.livingStatus === 'DECEASED'
                                    ? 'Passed away'
                                    : item.sourceRow.livingStatus === 'LIVING'
                                      ? 'Living'
                                      : 'Unknown'}
                                </div>
                                <div>
                                  Parents:{' '}
                                  {item.sourceRow.parentNames.length > 0
                                    ? item.sourceRow.parentNames.join(', ')
                                    : 'Not listed'}
                                </div>
                                {item.sourceRow.notes && (
                                  <div className="break-words">
                                    Note: {item.sourceRow.notes}
                                  </div>
                                )}
                              </dl>
                            </div>

                            {/* Candidate existing people */}
                            <div className="min-w-0 space-y-2">
                              <p className="text-[11px] font-semibold uppercase tracking-wide text-slate-500">
                                Already in {branchName(detail.branchId)}
                              </p>
                              {item.candidates.map((cand) => {
                                const isSelected =
                                  draft?.decision === 'SAME' &&
                                  draft.targetPersonId === cand.personId.toLowerCase();
                                return (
                                  <div
                                    key={cand.personId}
                                    className={`rounded-xl p-2.5 ${
                                      isSelected
                                        ? 'bg-[#F9ECED] ring-1 ring-inset ring-[#E7C2C8]'
                                        : 'bg-white'
                                    }`}
                                  >
                                    <div className="flex flex-wrap items-center gap-1.5">
                                      <span className="break-words text-sm font-semibold text-slate-900">
                                        {cand.nameNepali ?? cand.nameEnglish ?? 'Unnamed record'}
                                      </span>
                                      {cand.isClaimed && (
                                        <Badge variant="warning">Claimed by member</Badge>
                                      )}
                                    </div>
                                    {cand.nameEnglish && cand.nameNepali && (
                                      <p className="break-words text-slate-600">{cand.nameEnglish}</p>
                                    )}
                                    <dl className="mt-1 space-y-0.5 text-slate-600">
                                      <div>Born: {formatBirthSummary(cand)}</div>
                                      <div>
                                        Status:{' '}
                                        {cand.livingStatus === 'DECEASED'
                                          ? 'Passed away'
                                          : cand.livingStatus === 'LIVING'
                                            ? 'Living'
                                            : 'Unknown'}
                                      </div>
                                      <div>
                                        Parents:{' '}
                                        {cand.parentNames.length > 0
                                          ? cand.parentNames.join(', ')
                                          : 'Not listed'}
                                      </div>
                                    </dl>
                                    {canEditBatch && (
                                      <div className="mt-2">
                                        {cand.isClaimed ? (
                                          <p className="text-[11px] text-amber-800">
                                            A member has already claimed this record, so they must
                                            confirm new parent, child, or spouse links themselves.
                                          </p>
                                        ) : (
                                          <Button
                                            type="button"
                                            size="sm"
                                            variant={isSelected ? 'primary' : 'outline'}
                                            onClick={() =>
                                              setDraftDecisions((prev) => ({
                                                ...prev,
                                                [item.sourceId]: {
                                                  decision: 'SAME',
                                                  targetPersonId: cand.personId.toLowerCase(),
                                                },
                                              }))
                                            }
                                          >
                                            {isSelected ? 'Selected: Same person' : 'Same person'}
                                          </Button>
                                        )}
                                      </div>
                                    )}
                                  </div>
                                );
                              })}

                              {canEditBatch && (
                                <Button
                                  type="button"
                                  size="sm"
                                  variant={draft?.decision === 'DIFFERENT' ? 'primary' : 'outline'}
                                  onClick={() =>
                                    setDraftDecisions((prev) => ({
                                      ...prev,
                                      [item.sourceId]: {
                                        decision: 'DIFFERENT',
                                        targetPersonId: null,
                                      },
                                    }))
                                  }
                                >
                                  {draft?.decision === 'DIFFERENT'
                                    ? 'Selected: Different person'
                                    : 'Different person (add as new)'}
                                </Button>
                              )}

                              {!canEditBatch && item.decision && (
                                <Badge variant={item.decision === 'SAME' ? 'info' : 'neutral'}>
                                  {item.decision === 'SAME'
                                    ? 'Marked same person'
                                    : 'Marked different person'}
                                </Badge>
                              )}
                            </div>
                          </div>
                        </div>
                      );
                    })}
                  </div>
                </div>
              )}

              {/* Other problems from the latest server check */}
              {latestRun && otherIssues.length > 0 && (
                <Alert variant="error">
                  <p className="font-semibold">
                    {otherIssues.length}{' '}
                    {otherIssues.length === 1 ? 'problem needs' : 'problems need'} fixing before
                    this import can continue:
                  </p>
                  <ul className="mt-2 list-disc space-y-1 pl-5 text-xs">
                    {otherIssues.map((issue, idx) => (
                      <li key={`${issue.sourceId}-${issue.code}-${idx}`}>
                        {describeIssue(issue, detail.payload)}
                      </li>
                    ))}
                  </ul>
                </Alert>
              )}

              {runs.items.length > 0 && (
                <section aria-label="Import reports" className="space-y-2 border-t border-[#EDE3CF] pt-4">
                  <h3 className="text-sm font-semibold text-slate-900">Check history</h3>
                  <ul className="space-y-2 text-xs text-slate-700">
                    {runs.items.map((run) => (
                      <li key={run.id} className="rounded-xl bg-[#FAF8F5] p-3">
                        <div className="flex flex-wrap items-center justify-between gap-2">
                          <span className="font-medium text-slate-900">
                            Run #{run.sequence} · {formatDateTimeNepal(run.createdAt)}
                          </span>
                          <Badge variant={run.report.validationPassed ? 'success' : 'warning'}>
                            {run.report.validationPassed ? 'Passed' : 'Problems found'}
                          </Badge>
                        </div>
                        <p className="mt-1 text-slate-600">{run.reason}</p>
                      </li>
                    ))}
                  </ul>
                </section>
              )}

              {/* Family-by-family preview */}
              <div className="space-y-2 border-t border-[#EDE3CF] pt-4">
                <h3 className="text-sm font-semibold text-slate-900">Family preview</h3>
                <FamilyPreview families={stagedPreview.families} />
              </div>

              {/* Remove staged copy (Super Admin only, kept secondary) */}
              {isSuperAdmin && (
                <details className="rounded-xl bg-[#FAF8F5] p-3 text-xs">
                  <summary className="flex min-h-[44px] cursor-pointer items-center font-medium text-slate-700 sm:min-h-0">
                    Remove staged copy and reviewer notes
                  </summary>
                  <div className="mt-3 space-y-3">
                    <p className="text-slate-600">
                      Permanently erases the uploaded file and reviewer notes from staging. Check
                      summaries stay for record-keeping. This does not remove anyone already added
                      to the family tree.
                    </p>
                    <Field label="Reason" htmlFor="erase-reason" hint="At least 10 characters.">
                      <Textarea
                        id="erase-reason"
                        rows={2}
                        minLength={10}
                        maxLength={1000}
                        value={eraseReason}
                        onChange={(e) => setEraseReason(e.target.value)}
                      />
                    </Field>
                    <label className="flex min-h-[44px] items-start gap-2 py-1 text-slate-700 sm:min-h-0 sm:py-0">
                      <input
                        type="checkbox"
                        checked={eraseConfirmed}
                        onChange={(e) => setEraseConfirmed(e.target.checked)}
                        className="mt-0.5 rounded border-slate-300 text-maroon-700 focus:ring-maroon-600"
                      />
                      <span>I understand the staged file cannot be restored.</span>
                    </label>
                    <Button
                      type="button"
                      variant="danger"
                      size="sm"
                      disabled={busy || !eraseConfirmed || eraseReason.trim().length < 10}
                      onClick={() => void erasePayload()}
                    >
                      Remove staged copy
                    </Button>
                  </div>
                </details>
              )}
            </CardContent>
          </Card>
        </div>
      )}

      {/* Upload Spreadsheet Drawer */}
      <Dialog
        open={uploadOpen}
        onClose={() => setUploadOpen(false)}
        title="Upload a family spreadsheet"
        description="Everything in your file uploads as one batch. Nothing changes in the live family tree until a second person approves and adds it."
        variant="drawer"
        size="lg"
        isDirty={Boolean(parsedSheet || sourceJson.trim())}
      >
        <div className="space-y-4">
          <Tabs
            ariaLabel="Upload format"
            items={[
              { id: 'csv' as const, label: 'Spreadsheet (CSV)' },
              { id: 'json' as const, label: 'Advanced JSON' },
            ]}
            value={uploadTab}
            onChange={(next) => {
              setUploadTab(next);
              setError('');
            }}
          />

          {error && <Alert variant="error">{error}</Alert>}

          {uploadTab === 'csv' ? (
            <form onSubmit={stageFromCsv} className="space-y-4">
              <FilePicker
                id="family-csv-file"
                accept=".csv,text/csv"
                disabled={busy || checkingSheet}
                label="Choose CSV file"
                helperText="Up to 2,000 people in one batch. UTF-8 CSV from Excel or Google Sheets."
                fileName={csvFileName}
                onChange={(e) => void handleCsvSelect(e.target.files?.[0])}
                onClear={resetUploadForm}
              />

              {checkingSheet && <Alert variant="info">Checking spreadsheet...</Alert>}

              {parsedSheet && (
                <div className="space-y-4">
                  <div className="rounded-xl bg-[#FAF8F5] p-3.5 text-sm">
                    <p className="font-semibold text-slate-900">
                      {formatSummaryLine(
                        activeRows.length,
                        parsedSheet.coupleCount,
                        parsedSheet.generationCount,
                      )}
                    </p>
                    <p className="mt-1 text-xs text-slate-600">
                      BS birth dates, husband/wife links, and reviewer notes are included in this
                      single batch. Notes stay private for reviewers and are never published on the
                      person.{' '}
                      {parsedSheet.skippedExamples > 0 &&
                        `${parsedSheet.skippedExamples} example row${parsedSheet.skippedExamples === 1 ? '' : 's'} skipped. `}
                      {parsedSheet.skippedBlankRows > 0 &&
                        `${parsedSheet.skippedBlankRows} blank row${parsedSheet.skippedBlankRows === 1 ? '' : 's'} skipped.`}
                    </p>
                  </div>

                  {csvErrors.length > 0 && (
                    <Alert variant="error">
                      <p className="font-semibold">
                        Fix {csvErrors.length}{' '}
                        {csvErrors.length === 1 ? 'problem' : 'problems'} in your spreadsheet:
                      </p>
                      <ul className="mt-2 max-h-48 list-disc space-y-1 overflow-auto pl-5 text-xs">
                        {csvErrors.map((p, idx) => (
                          <li key={idx}>{p.message}</li>
                        ))}
                      </ul>
                    </Alert>
                  )}

                  {csvWarnings.length > 0 && (
                    <Alert variant="warning">
                      <p className="font-semibold">
                        Please check {csvWarnings.length} duplicate{' '}
                        {csvWarnings.length === 1 ? 'name' : 'names'} inside this file:
                      </p>
                      <ul className="mt-2 max-h-40 space-y-1.5 overflow-auto text-xs">
                        {csvWarnings.map((p, idx) => (
                          <li key={idx} className="flex flex-wrap items-center justify-between gap-2">
                            <span>{p.message}</span>
                            {p.rowNumber !== null && (
                              <Button
                                type="button"
                                variant="outline"
                                size="sm"
                                onClick={() => toggleSkipRow(p.rowNumber!)}
                              >
                                {skippedRows.has(p.rowNumber) ? 'Keep row' : 'Skip this row'}
                              </Button>
                            )}
                          </li>
                        ))}
                      </ul>
                    </Alert>
                  )}

                  <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                    <Field label="Branch" htmlFor="import-branch" required>
                      <Select
                        id="import-branch"
                        required
                        value={selectedBranchId}
                        onChange={(e) => setSelectedBranchId(e.target.value)}
                      >
                        <option value="">Choose a branch</option>
                        {branches.map((b) => (
                          <option key={b.id} value={b.id}>
                            {b.nameEnglish}
                          </option>
                        ))}
                      </Select>
                    </Field>
                    <Field label="Short title" htmlFor="import-title" required>
                      <Input
                        id="import-title"
                        required
                        maxLength={70}
                        value={datasetTitle}
                        onChange={(e) => setDatasetTitle(e.target.value)}
                        placeholder="e.g. Pokhara family book"
                      />
                    </Field>
                  </div>

                  <Field
                    label="Where did this list come from?"
                    htmlFor="import-desc"
                    required
                    hint="At least 10 characters."
                  >
                    <Textarea
                      id="import-desc"
                      required
                      minLength={10}
                      maxLength={1000}
                      rows={2}
                      value={sourceDescription}
                      onChange={(e) => setSourceDescription(e.target.value)}
                      placeholder="e.g. Typed from the old family register kept by our branch."
                    />
                  </Field>

                  {needsConsent && (
                    <label className="flex min-h-[44px] items-start gap-2 rounded-xl bg-[#FAF8F5] p-3 text-xs text-slate-700">
                      <input
                        type="checkbox"
                        checked={livingConsentConfirmed}
                        onChange={(e) => setLivingConsentConfirmed(e.target.checked)}
                        className="mt-0.5 rounded border-slate-300 text-maroon-700 focus:ring-maroon-600"
                      />
                      <span>
                        I confirm we have permission to record the living people in this file.
                        Everyone added stays private.
                      </span>
                    </label>
                  )}

                  {csvErrors.length === 0 && activeRows.length > 0 && (
                    <details className="rounded-xl bg-[#FAF8F5] p-3">
                      <summary className="flex min-h-[44px] cursor-pointer items-center text-xs font-semibold text-slate-900 sm:min-h-0">
                        Preview family groups ({parsedSheet.families.length})
                      </summary>
                      <div className="mt-3 max-h-72 overflow-auto">
                        <FamilyPreview families={parsedSheet.families} />
                      </div>
                    </details>
                  )}
                </div>
              )}

              <div className="flex flex-wrap justify-end gap-2 border-t border-slate-100 pt-4">
                <Button type="button" variant="outline" size="sm" onClick={() => setUploadOpen(false)}>
                  Cancel
                </Button>
                <Button
                  type="submit"
                  variant="primary"
                  size="sm"
                  disabled={
                    busy ||
                    checkingSheet ||
                    !parsedSheet ||
                    csvErrors.length > 0 ||
                    activeRows.length === 0 ||
                    !selectedBranchId ||
                    sourceDescription.trim().length < 10 ||
                    (needsConsent && !livingConsentConfirmed)
                  }
                >
                  {busy ? 'Uploading and checking...' : 'Upload and check'}
                </Button>
              </div>
            </form>
          ) : (
            <form onSubmit={stageFromJson} className="space-y-4">
              <FilePicker
                id="import-json-file"
                accept=".json,application/json"
                disabled={busy}
                label="Choose JSON file"
                helperText="Maximum size: 8 MB"
                fileName={sourceJsonFileName}
                onChange={(e) => void handleJsonSelect(e.target.files?.[0])}
                onClear={() => {
                  setSourceJson('');
                  setSourceJsonFileName('');
                }}
              />
              <Field label="Source JSON" htmlFor="source-json" required>
                <Textarea
                  id="source-json"
                  required
                  disabled={busy}
                  value={sourceJson}
                  maxLength={8388608}
                  onChange={(e) => setSourceJson(e.target.value)}
                  rows={8}
                  className="font-mono text-xs"
                />
              </Field>
              <div className="flex flex-wrap justify-end gap-2 border-t border-slate-100 pt-4">
                <Button type="button" variant="outline" size="sm" onClick={() => setUploadOpen(false)}>
                  Cancel
                </Button>
                <Button
                  type="submit"
                  variant="primary"
                  size="sm"
                  disabled={busy || !sourceJson.trim()}
                >
                  Upload JSON
                </Button>
              </div>
            </form>
          )}
        </div>
      </Dialog>
    </PageContainer>
  );
}

function TimelineRow({
  done,
  label,
  who,
  when,
  note,
}: {
  done: boolean;
  label: string;
  who?: string;
  when?: string;
  note?: string;
}) {
  return (
    <li className="flex items-start gap-2.5">
      <span
        aria-hidden="true"
        className={`mt-1.5 h-2.5 w-2.5 shrink-0 rounded-full ${
          done ? 'bg-emerald-600' : 'bg-slate-300'
        }`}
      />
      <div className="min-w-0">
        <p className={done ? 'font-medium text-slate-900' : 'text-slate-500'}>
          {label}
          {who ? ` · ${who}` : ''}
          {when ? ` · ${when}` : ''}
        </p>
        {note && <p className="text-xs text-slate-500">{note}</p>}
      </div>
    </li>
  );
}
