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
  buildKeptDetailsCsv,
  buildPreviewFromPayload,
  buildTemplateCsv,
  formatSummaryLine,
  parseFamilyCsv,
  splitIntoServerBatches,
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

type Page = { items: GenealogyImportBatch[]; nextAfter: string | null };
type Runs = { items: GenealogyImportRun[]; nextBefore: number | null };
type Branch = { id: string; nameEnglish: string; nameNepali?: string };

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
  return `Account ${actorId.slice(0, 8)}`;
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

export default function ImportsPage() {
  const { accessToken, user, isLoading } = useAuth();
  const ask = useAsk();
  const tokenRef = useRef(accessToken);
  const epoch = useRef(0);
  tokenRef.current = accessToken;

  const isSuperAdmin = Boolean(user?.roles.includes(Role.SUPER_ADMIN));
  const isBranchAdmin = Boolean(user?.roles.includes(Role.BRANCH_ADMIN));
  const permitted = isSuperAdmin || isBranchAdmin;
  const valid = (token: string, e: number) => tokenRef.current === token && epoch.current === e;

  const [branches, setBranches] = useState<Branch[]>([]);
  const [catalog, setCatalog] = useState<Page>({ items: [], nextAfter: null });
  const [detail, setDetail] = useState<GenealogyImportDetail | null>(null);
  const [runs, setRuns] = useState<Runs>({ items: [], nextBefore: null });
  const [promotion, setPromotion] = useState<GenealogyImportPromotionStatus | null>(null);
  const [switchOff, setSwitchOff] = useState(false);

  const [busy, setBusy] = useState(false);
  const [checkingSheet, setCheckingSheet] = useState(false);
  const [error, setError] = useState('');
  const [blockerLines, setBlockerLines] = useState<string[]>([]);
  const [notice, setNotice] = useState<{ type: 'success' | 'info' | 'warning'; text: string } | null>(null);

  const [lookupBatchId, setLookupBatchId] = useState('');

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
  const [includeExtras, setIncludeExtras] = useState(false);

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
    if (!accessToken || !isSuperAdmin) return;
    const e = ++epoch.current;
    const token = accessToken;
    setBusy(true);
    setError('');
    setBlockerLines([]);
    ApiClient.genealogyImports<Page>('', token)
      .then((c) => {
        if (valid(token, e)) setCatalog(c);
      })
      .catch((x: unknown) => {
        if (valid(token, e)) setError(plainImportError(x, 'Unable to load imports.'));
      })
      .finally(() => {
        if (valid(token, e)) setBusy(false);
      });
  }, [accessToken, isSuperAdmin]); // eslint-disable-line react-hooks/exhaustive-deps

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
        const msg = x instanceof Error ? x.message : '';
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
      setRuns({ items: [], nextBefore: null });
      setPromotion(null);
      setEraseReason('');
      setEraseConfirmed(false);
      setError('');
      setBlockerLines([]);
      setNotice(null);
      requestKey.current = null;
      setBusy(true);
      try {
        if (isSuperAdmin) {
          const [d, r] = await Promise.all([
            ApiClient.genealogyImports<GenealogyImportDetail>(`/${encodeURIComponent(id)}`, token),
            ApiClient.genealogyImports<Runs>(`/${encodeURIComponent(id)}/runs`, token),
          ]);
          if (!valid(token, e)) return;
          setDetail(d);
          setRuns(r);
          await loadPromotionStatus(id, token, e);
        } else {
          const status = await ApiClient.genealogyImports<GenealogyImportPromotionStatus>(
            `/${encodeURIComponent(id)}/promotion`,
            token,
          );
          if (valid(token, e)) {
            setPromotion(status);
            setSwitchOff(false);
          }
        }
      } catch (x: unknown) {
        if (!valid(token, e)) return;
        const status = x instanceof ApiError ? x.status : undefined;
        const msg = x instanceof Error ? x.message : '';
        if (isSwitchOffError(status, msg)) {
          setSwitchOff(true);
          setPromotion(null);
        } else {
          setError(plainImportError(x, 'Unable to load this import.'));
        }
      } finally {
        if (valid(token, e)) setBusy(false);
      }
    },
    [accessToken, isSuperAdmin, loadPromotionStatus], // eslint-disable-line react-hooks/exhaustive-deps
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
    setRuns({ items: [], nextBefore: null });
    setPromotion(null);
    setSwitchOff(false);
    setError('');
    setBlockerLines([]);
    setNotice(null);
    if (!accessToken || !permitted) return;
    const params =
      typeof window !== 'undefined' ? new URLSearchParams(window.location.search) : null;
    const requestedBatch = params?.get('batch');
    if (isSuperAdmin) {
      loadBatches();
    }
    if (requestedBatch) {
      setLookupBatchId(requestedBatch);
      void select(requestedBatch);
    }
  }, [accessToken, permitted, isSuperAdmin]); // eslint-disable-line react-hooks/exhaustive-deps

  function resetUploadForm() {
    setCsvFileName('');
    setParsedSheet(null);
    setSkippedRows(new Set());
    setLivingConsentConfirmed(false);
    setIncludeExtras(false);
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
      if (file.size > 5 * 1024 * 1024) {
        setError('This file is larger than 5 MB. Save it as a plain CSV and try again.');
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
    if (file.size > 1048576) {
      setError('This JSON file is larger than 1 MB.');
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
  const hasExtras = Boolean(
    parsedSheet &&
      (parsedSheet.extrasCount.birthYears > 0 ||
        parsedSheet.extrasCount.couples > 0 ||
        parsedSheet.extrasCount.notes > 0),
  );
  const splitPreview = useMemo(() => {
    if (!parsedSheet || !selectedBranchId || activeRows.length === 0) return null;
    return splitIntoServerBatches(parsedSheet, {
      datasetKey: datasetTitle || 'FAMILY_IMPORT',
      branchId: selectedBranchId,
      sourceDescription: sourceDescription || `Spreadsheet import from ${csvFileName || 'upload'}`,
      livingConsentConfirmed,
      includeExtrasAsReviewOnly: includeExtras,
      skipRows: skippedRows,
    });
  }, [
    parsedSheet,
    selectedBranchId,
    datasetTitle,
    sourceDescription,
    csvFileName,
    livingConsentConfirmed,
    includeExtras,
    skippedRows,
    activeRows.length,
  ]);

  async function stageFromCsv(event: FormEvent) {
    event.preventDefault();
    if (!accessToken || !parsedSheet || !splitPreview) return;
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

    try {
      const created: GenealogyImportBatch[] = [];
      for (const part of splitPreview.batches) {
        const batch = await ApiClient.genealogyImports<GenealogyImportBatch>(
          '',
          token,
          'POST',
          part.payload,
        );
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
        created.push(batch);
      }

      const lastBatch = created[created.length - 1];
      const [c, d, r] = await Promise.all([
        ApiClient.genealogyImports<Page>('', token),
        ApiClient.genealogyImports<GenealogyImportDetail>(`/${encodeURIComponent(lastBatch.id)}`, token),
        ApiClient.genealogyImports<Runs>(`/${encodeURIComponent(lastBatch.id)}/runs`, token),
      ]);
      if (!valid(token, e)) return;
      setCatalog(c);
      setDetail(d);
      setRuns(r);
      setUploadOpen(false);
      resetUploadForm();
      setNotice({
        type: 'success',
        text:
          created.length === 1
            ? 'Spreadsheet uploaded and checked. Review the results below.'
            : `Uploaded and checked in ${created.length} parts (the server accepts up to 200 people per batch).`,
      });
      await loadPromotionStatus(lastBatch.id, token, e);
    } catch (x: unknown) {
      if (valid(token, e)) setError(plainImportError(x, 'Upload failed.'));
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
    try {
      if (new TextEncoder().encode(sourceJson).length > 1048576) {
        throw new Error('This JSON file is larger than 1 MB.');
      }
      const b = await ApiClient.genealogyImports<GenealogyImportBatch>(
        '',
        token,
        'POST',
        JSON.parse(sourceJson),
      );
      const [c, d] = await Promise.all([
        ApiClient.genealogyImports<Page>('', token),
        ApiClient.genealogyImports<GenealogyImportDetail>(`/${encodeURIComponent(b.id)}`, token),
      ]);
      if (!valid(token, e)) return;
      setCatalog(c);
      setDetail(d);
      setRuns({ items: d.runs, nextBefore: d.runs.length === 50 ? d.runs[49].sequence : null });
      setUploadOpen(false);
      resetUploadForm();
      setNotice({ type: 'success', text: 'Batch uploaded. Run a check to review it.' });
      await loadPromotionStatus(b.id, token, e);
    } catch (x: unknown) {
      if (valid(token, e)) setError(plainImportError(x, 'Upload failed.'));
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
      const r = await ApiClient.genealogyImports<Runs>(
        `/${encodeURIComponent(detail.id)}/runs`,
        token,
      );
      if (!valid(token, e)) return;
      setRuns(r);
      requestKey.current = null;
      await loadPromotionStatus(detail.id, token, e);
      setNotice({
        type: r.items[0]?.report.validationPassed ? 'success' : 'warning',
        text: r.items[0]?.report.validationPassed
          ? 'Check passed. Ready to send for approval.'
          : 'Problems were found. Read the list below.',
      });
    } catch (x: unknown) {
      if (valid(token, e)) setError(plainImportError(x, 'Check failed.'));
    } finally {
      if (valid(token, e)) setBusy(false);
    }
  }

  async function sendForApproval() {
    if (!accessToken) return;
    const batchId = detail?.id ?? promotion?.batchId;
    const hash = detail?.sourceHash;
    if (!batchId || !hash) {
      setError('Open this import batch from a Super Admin link that includes its source check.');
      return;
    }
    const answer = await ask({
      title: 'Send this import for approval?',
      message: 'A different Super Admin will need to approve it before anyone is added to the family tree.',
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
        `/${encodeURIComponent(batchId)}/promotion/review`,
        token,
        'POST',
        { sourceHash: hash },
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
      message: 'You are confirming you checked the preview. Nobody is added yet — you can add everything in the next step.',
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
      message: 'All people and parent-child links in this batch will be added together as private records. Nobody gets a notification. You can undo this import within 30 days if nothing else depends on it.',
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
        text: `Added ${result.createdPersons} ${result.createdPersons === 1 ? 'person' : 'people'} and ${result.createdParentLinks} parent-child ${result.createdParentLinks === 1 ? 'link' : 'links'}. Nobody was notified.`,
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
      message: 'This archives the people added by this batch and removes its parent-child links. Existing people are never touched.',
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
        text: `Import undone: archived ${result.archivedPersons} ${result.archivedPersons === 1 ? 'person' : 'people'} and removed ${result.removedParentLinks} parent-child ${result.removedParentLinks === 1 ? 'link' : 'links'}.`,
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
        setDetail(null);
        setPromotion(null);
        setEraseReason('');
        setEraseConfirmed(false);
        setNotice({ type: 'info', text: 'The staged copy was permanently removed. Past check summaries remain.' });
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
  const duplicateIssues = useMemo(
    () =>
      latestRun?.report.issues.filter((i) => i.code === 'TARGET_NAME_DUPLICATE_CANDIDATE') ?? [],
    [latestRun],
  );
  const otherIssues = useMemo(
    () =>
      latestRun?.report.issues.filter((i) => i.code !== 'TARGET_NAME_DUPLICATE_CANDIDATE') ?? [],
    [latestRun],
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
  const canSendForApproval =
    isBranchAdmin &&
    !switchOff &&
    Boolean(latestRun?.report.validationPassed) &&
    (!promotion ||
      promotion.state === 'NOT_STARTED' ||
      promotion.state === 'STEWARD_REVIEWED' ||
      promotion.state === 'APPROVED');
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
        description="Download the template, fill in rows from the family book, check everything safely, then have a second person approve before anyone is added to the tree."
        actions={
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
            {isSuperAdmin && (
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
            )}
          </div>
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
            onRetry={isSuperAdmin ? loadBatches : undefined}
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
          <div className="rounded-lg border border-slate-200 bg-slate-50/70 p-3">
            <p className="font-semibold text-slate-900">1. Fill in rows</p>
            <p className="mt-1 text-xs leading-relaxed text-slate-600">
              Keep row numbers unique. Nepali digits (०१२३) are understood. Leave birth year blank
              if you do not know it — never guess.
            </p>
          </div>
          <div className="rounded-lg border border-slate-200 bg-slate-50/70 p-3">
            <p className="font-semibold text-slate-900">2. Link families by row</p>
            <p className="mt-1 text-xs leading-relaxed text-slate-600">
              Put a parent&apos;s row number in Father&apos;s row or Mother&apos;s row. Example rows
              in the template are skipped automatically.
            </p>
          </div>
          <div className="rounded-lg border border-slate-200 bg-slate-50/70 p-3">
            <p className="font-semibold text-slate-900">3. Two people approve</p>
            <p className="mt-1 text-xs leading-relaxed text-slate-600">
              A Branch Admin sends the checked batch; a different Super Admin approves it and adds
              everyone together. Added records stay private and nobody is notified.
            </p>
          </div>
        </CardContent>
      </Card>

      {/* Branch-admin-only view */}
      {!isSuperAdmin && isBranchAdmin && (
        <Card>
          <CardHeader>
            <CardTitle className="text-base">Review an import for your branch</CardTitle>
            <CardDescription>
              Uploading spreadsheets and viewing the full batch list require a Super Admin. Paste a
              batch ID shared with you to check its status.
            </CardDescription>
          </CardHeader>
          <CardContent className="space-y-4">
            <form
              className="flex flex-wrap items-end gap-2"
              onSubmit={(e) => {
                e.preventDefault();
                if (lookupBatchId.trim()) void select(lookupBatchId.trim());
              }}
            >
              <Field label="Import batch ID" htmlFor="branch-batch-id" className="min-w-0 flex-1 basis-56">
                <Input
                  id="branch-batch-id"
                  value={lookupBatchId}
                  onChange={(e) => setLookupBatchId(e.target.value)}
                  placeholder="Paste the batch ID"
                />
              </Field>
              <Button type="submit" variant="primary" disabled={busy || !lookupBatchId.trim()}>
                Open batch
              </Button>
            </form>
            {promotion && (
              <div className="space-y-2 rounded-lg border border-slate-200 bg-slate-50 p-3 text-sm">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <span className="font-medium text-slate-900">Status</span>
                  <Badge variant={STATE_BADGE[promotion.state].variant}>
                    {STATE_BADGE[promotion.state].label}
                  </Badge>
                </div>
                {promotion.stewardAt && (
                  <p className="text-xs text-slate-600">
                    Sent by {actorLabel(promotion.stewardId, user?.id)} on{' '}
                    {formatDateTimeNepal(promotion.stewardAt)}
                  </p>
                )}
              </div>
            )}
          </CardContent>
        </Card>
      )}

      {/* Super Admin batch list */}
      {isSuperAdmin && (
        busy && catalog.items.length === 0 ? (
          <div className="space-y-3" aria-label="Loading import batches">
            <Skeleton className="h-16 w-full rounded-xl" />
            <Skeleton className="h-16 w-full rounded-xl" />
          </div>
        ) : catalog.items.length === 0 ? (
          <EmptyState
            icon={FileSpreadsheet}
            title="No family imports yet"
            description="Download the spreadsheet template above, enter a family, and upload the CSV to check it safely."
            action={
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
            }
          />
        ) : (
          <div className="space-y-2.5" aria-label="Saved import batches">
            {catalog.items.map((b) => (
              <button
                key={b.id}
                type="button"
                disabled={busy}
                onClick={() => void select(b.id)}
                className={`flex min-h-[44px] w-full flex-wrap items-center justify-between gap-2 rounded-xl border px-4 py-3.5 text-left text-sm transition disabled:opacity-50 ${
                  detail?.id === b.id
                    ? 'border-maroon-500 bg-maroon-50/50'
                    : 'border-slate-200 bg-white hover:border-maroon-300'
                }`}
              >
                <div className="min-w-0">
                  <p className="truncate font-semibold text-slate-900">{b.datasetKey}</p>
                  <p className="truncate text-xs text-slate-500">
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
        )
      )}

      {/* Selected batch details */}
      {detail && stagedPreview && (
        <div className="space-y-5">
          <Card>
            <CardHeader>
              <div className="flex flex-wrap items-start justify-between gap-3">
                <div className="min-w-0">
                  <CardTitle className="break-words">{detail.datasetKey}</CardTitle>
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
              <div className="rounded-xl border border-slate-200 bg-slate-50/70 p-4">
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

              {/* Action bar */}
              <div className="flex flex-wrap items-center gap-2">
                {promotion?.state !== 'PROMOTED' && promotion?.state !== 'ROLLED_BACK' && (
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

              {/* Helpful plain-language guidance for dual approval */}
              {!switchOff && promotion?.state === 'STEWARD_REVIEWED' && isSameSteward && (
                <Alert variant="info">
                  You sent this import for approval. A different Super Admin must sign in and
                  approve it before anyone can be added.
                </Alert>
              )}

              {!switchOff &&
                latestRun?.report.validationPassed &&
                !isBranchAdmin &&
                (!promotion || promotion.state === 'NOT_STARTED') && (
                  <Alert variant="info">
                    This batch passed every check. Next, a Branch Admin for{' '}
                    <strong>{branchName(detail.branchId)}</strong> must open this page and click{' '}
                    <strong>Send for approval</strong>. Share this link with them:{' '}
                    <span className="break-all font-mono text-xs">/imports?batch={detail.id}</span>
                  </Alert>
                )}

              {/* Problems from the latest server check */}
              {latestRun && !latestRun.report.validationPassed && (
                <div className="space-y-3" aria-label="Problems found">
                  {duplicateIssues.length > 0 && (
                    <Alert variant="warning">
                      <p className="font-semibold">
                        Possible same person already in this branch ({duplicateIssues.length})
                      </p>
                      <p className="mt-1 text-xs">
                        The server does not send the existing person&apos;s details or allow marking
                        a match as &ldquo;different person&rdquo; from here, so these rows are
                        blocked. Nothing will ever be merged automatically.
                      </p>
                      <div className="mt-3 space-y-2">
                        {duplicateIssues.map((issue, idx) => {
                          const p = detail.payload.persons.find(
                            (person) => person.sourceId === issue.sourceId,
                          );
                          return (
                            <div
                              key={`${issue.sourceId}-${idx}`}
                              className="grid grid-cols-1 gap-2 rounded-lg border border-amber-200 bg-white p-3 text-xs sm:grid-cols-2"
                            >
                              <div>
                                <p className="font-semibold text-slate-500">In your spreadsheet</p>
                                <p className="mt-0.5 text-sm font-semibold text-slate-900">
                                  {p?.nameNepali ?? issue.sourceId}
                                </p>
                                {p?.nameEnglish && (
                                  <p className="text-slate-600">{p.nameEnglish}</p>
                                )}
                              </div>
                              <div>
                                <p className="font-semibold text-slate-500">Already in the tree</p>
                                <p className="mt-0.5 text-slate-700">
                                  Same name exists in {branchName(detail.branchId)}. Check the{' '}
                                  <Link href="/people" className="font-medium underline">
                                    People list
                                  </Link>{' '}
                                  to compare them, then remove or rename this row in your
                                  spreadsheet.
                                </p>
                              </div>
                            </div>
                          );
                        })}
                      </div>
                    </Alert>
                  )}

                  {otherIssues.length > 0 && (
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
                </div>
              )}

              {/* Family-by-family preview */}
              <div className="space-y-2 border-t border-slate-200 pt-4">
                <h3 className="text-sm font-semibold text-slate-900">Family preview</h3>
                <FamilyPreview families={stagedPreview.families} />
              </div>

              {/* Remove staged copy (kept secondary) */}
              <details className="rounded-lg border border-slate-200 bg-slate-50 p-3 text-xs">
                <summary className="cursor-pointer font-medium text-slate-700">
                  Remove staged copy
                </summary>
                <div className="mt-3 space-y-3">
                  <p className="text-slate-600">
                    Permanently erases the uploaded file from staging. Check summaries stay for
                    record-keeping. This does not remove anyone already added to the family tree.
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
                  <label className="flex items-start gap-2 text-slate-700">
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
            </CardContent>
          </Card>
        </div>
      )}

      {/* Upload Spreadsheet Drawer */}
      <Dialog
        open={uploadOpen}
        onClose={() => setUploadOpen(false)}
        title="Upload a family spreadsheet"
        description="Nothing changes in the live family tree until a second person approves and adds it."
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
                helperText="Up to 2,000 rows. UTF-8 CSV from Excel or Google Sheets."
                fileName={csvFileName}
                onChange={(e) => void handleCsvSelect(e.target.files?.[0])}
                onClear={resetUploadForm}
              />

              {checkingSheet && <Alert variant="info">Checking spreadsheet...</Alert>}

              {parsedSheet && (
                <div className="space-y-4">
                  <div className="rounded-xl border border-slate-200 bg-slate-50 p-3.5 text-sm">
                    <p className="font-semibold text-slate-900">
                      {formatSummaryLine(
                        activeRows.length,
                        parsedSheet.coupleCount,
                        parsedSheet.generationCount,
                      )}
                    </p>
                    <p className="mt-1 text-xs text-slate-600">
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

                  {hasExtras && (
                    <Alert variant="info">
                      <p className="font-semibold">
                        Extra details kept safe ({parsedSheet.extrasCount.birthYears} birth{' '}
                        {parsedSheet.extrasCount.birthYears === 1 ? 'year' : 'years'},{' '}
                        {parsedSheet.extrasCount.couples}{' '}
                        {parsedSheet.extrasCount.couples === 1 ? 'couple' : 'couples'},{' '}
                        {parsedSheet.extrasCount.notes}{' '}
                        {parsedSheet.extrasCount.notes === 1 ? 'note' : 'notes'})
                      </p>
                      <p className="mt-1 text-xs">
                        The server currently adds people and parent-child links automatically. BS
                        birth years, couple links, and notes are shown in the preview below and held
                        back unless you tick the box to stage them for manual review.
                      </p>
                      <div className="mt-2 flex flex-wrap items-center gap-2">
                        <Button
                          type="button"
                          variant="outline"
                          size="sm"
                          onClick={() =>
                            downloadCsv(
                              'family-kept-details.csv',
                              buildKeptDetailsCsv(parsedSheet),
                            )
                          }
                        >
                          <Download className="h-3.5 w-3.5" aria-hidden="true" />
                          Save copy with all notes &amp; years
                        </Button>
                      </div>
                      <label className="mt-2.5 flex items-start gap-2 text-xs text-slate-700">
                        <input
                          type="checkbox"
                          checked={includeExtras}
                          onChange={(e) => setIncludeExtras(e.target.checked)}
                          className="mt-0.5 rounded border-slate-300 text-maroon-700 focus:ring-maroon-600"
                        />
                        <span>
                          Include BS years, couples, and notes in the staged file (marks those rows
                          for manual review before adding).
                        </span>
                      </label>
                    </Alert>
                  )}

                  {splitPreview && splitPreview.batches.length > 1 && (
                    <Alert variant="warning">
                      This file has {activeRows.length} people. The server accepts up to 200 people
                      per batch, so it will be uploaded as {splitPreview.batches.length} separate
                      batches in generation order. Parent links across parts must be linked after
                      the earlier part is added.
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
                    <label className="flex items-start gap-2 rounded-lg border border-slate-200 bg-slate-50 p-3 text-xs text-slate-700">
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
                    <details className="rounded-lg border border-slate-200 bg-slate-50 p-3">
                      <summary className="cursor-pointer text-xs font-semibold text-slate-900">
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
                helperText="Maximum size: 1 MB"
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
                  maxLength={1048576}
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
