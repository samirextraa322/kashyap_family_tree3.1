'use client';

import React, { useState, useEffect } from 'react';
import Link from 'next/link';
import { User } from 'lucide-react';
import { ProfilePhoto } from '../../components/ProfilePhoto';
import { useAuth } from '../../context/auth-context';
import { ApiClient } from '../../lib/api-client';
import { formatEnumLabel, isUuid } from '../../lib/format';
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
  ErrorState,
  Field,
  IdWithCopy,
  Input,
  PageContainer,
  PageHeader,
  Select,
  Skeleton,
  Textarea,
} from '../../components/ui';
import { UpdateProfileDto, PrivacySettingsDto, VisibilityScope } from '@kashyap/contracts';

export default function ProfileAdminPage() {
  const { user, accessToken, isLoading } = useAuth();
  const [profile, setProfile] = useState<any>(null);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState('');
  const [saving, setSaving] = useState(false);
  const [message, setMessage] = useState<{ type: 'success' | 'error'; text: string } | null>(null);

  const [profileForm, setProfileForm] = useState<UpdateProfileDto>({
    occupation: '',
    education: '',
    biography: '',
    currentAddress: '',
  });
  const [privacy, setPrivacy] = useState<PrivacySettingsDto>({
    profileVisibility: 'VERIFIED_COMMUNITY',
    contactVisibility: 'IMMEDIATE_FAMILY',
    addressVisibility: 'PRIVATE',
  });

  const [preferences, setPreferences] = useState({
    pushEnabled: true,
    smsEnabled: true,
    emailEnabled: false,
    familyEventsEnabled: true,
    juthoAlertsEnabled: true,
    communityPostsEnabled: false,
  });

  useEffect(() => {
    if (isLoading) return;
    void loadProfile();
  }, [accessToken, isLoading]); // eslint-disable-line react-hooks/exhaustive-deps

  async function loadProfile() {
    if (isLoading || !accessToken) return;
    setLoading(true);
    setLoadError('');
    try {
      const data = await ApiClient.getProfile(accessToken);
      setProfile(data);
      const p = data?.person || data?.personDetail || data;
      if (p) {
        setProfileForm({
          occupation: p.occupation || '',
          education: p.education || '',
          biography: p.biography || '',
          currentAddress: p.currentAddress || p.current_address || '',
        });
      }
      if (data.privacySettings) setPrivacy(data.privacySettings);
      if (data.preferences) setPreferences(data.preferences);
    } catch (err: unknown) {
      setLoadError(err instanceof Error ? err.message : 'Unable to load profile');
    } finally {
      setLoading(false);
    }
  }

  async function saveProfile() {
    const activeToken =
      accessToken ||
      (typeof window !== 'undefined' ? localStorage.getItem('kashyap_admin_access_token') : null);
    if (!activeToken) return;
    setSaving(true);
    setMessage(null);
    try {
      const updated = await ApiClient.updateProfile(activeToken, profileForm);
      if (updated?.person) {
        setProfile(updated);
        setProfileForm({
          occupation: updated.person.occupation || '',
          education: updated.person.education || '',
          biography: updated.person.biography || '',
          currentAddress: updated.person.currentAddress || updated.person.current_address || '',
        });
      }
      setMessage({ type: 'success', text: 'Profile details saved successfully.' });
    } catch (err: unknown) {
      setMessage({
        type: 'error',
        text: err instanceof Error ? err.message : 'Failed to save profile',
      });
    } finally {
      setSaving(false);
    }
  }

  async function savePrivacy() {
    const activeToken =
      accessToken ||
      (typeof window !== 'undefined' ? localStorage.getItem('kashyap_admin_access_token') : null);
    if (!activeToken) return;
    setSaving(true);
    setMessage(null);
    try {
      await ApiClient.updatePrivacySettings(activeToken, privacy);
      setMessage({ type: 'success', text: 'Privacy settings updated successfully.' });
    } catch (err: unknown) {
      setMessage({
        type: 'error',
        text: err instanceof Error ? err.message : 'Failed to update privacy settings',
      });
    } finally {
      setSaving(false);
    }
  }

  async function savePreferences() {
    const activeToken =
      accessToken ||
      (typeof window !== 'undefined' ? localStorage.getItem('kashyap_admin_access_token') : null);
    if (!activeToken) return;
    setSaving(true);
    setMessage(null);
    try {
      await ApiClient.updateNotificationPreferences(activeToken, preferences);
      setMessage({ type: 'success', text: 'Notification preferences saved successfully.' });
    } catch (err: unknown) {
      setMessage({
        type: 'error',
        text: err instanceof Error ? err.message : 'Failed to save preferences',
      });
    } finally {
      setSaving(false);
    }
  }

  if (loading) {
    return (
      <PageContainer width="reading" aria-label="Loading profile">
        <Skeleton className="h-9 w-64" />
        <Skeleton className="h-28 w-full rounded-xl" />
        <Skeleton className="h-64 w-full rounded-xl" />
      </PageContainer>
    );
  }

  const verifiedMember = Boolean(profile?.personId && profile?.roles?.includes('VERIFIED_MEMBER'));

  const displayName =
    profile?.person?.primaryNameNepali ||
    profile?.person?.primaryNameEnglish ||
    (profile?.email && !isUuid(profile.email) ? profile.email : '') ||
    (profile?.phoneNumber || user?.phoneNumber || '') ||
    'Administrator account';

  const roleSummary = user?.roles?.length
    ? user.roles.map((r) => formatEnumLabel(String(r))).join(', ')
    : 'Member';

  return (
    <PageContainer width="reading">
      <PageHeader
        eyebrow="Account"
        title="Profile and privacy settings"
        description="Manage personal details, visibility scope, and notification channels."
      />

      {loadError && (
        <ErrorState
          title="Could not load profile"
          message={loadError}
          onRetry={() => void loadProfile()}
        />
      )}
      {message && (
        <Alert variant={message.type === 'success' ? 'success' : 'error'}>{message.text}</Alert>
      )}

      {/* Identity Card */}
      <Card>
        <CardContent className="flex flex-wrap items-start gap-4">
          <div className="flex h-14 w-14 shrink-0 items-center justify-center rounded-full border border-maroon-200 bg-maroon-50 text-maroon-700">
            <User className="h-7 w-7" aria-hidden="true" />
          </div>
          <div className="min-w-0 space-y-1.5">
            <h2
              lang={profile?.person?.primaryNameNepali ? 'ne' : undefined}
              className="break-words text-lg font-bold text-slate-900"
            >
              {displayName}
            </h2>
            {profile?.person?.primaryNameNepali && profile?.person?.primaryNameEnglish && (
              <p className="break-words text-sm text-slate-600">{profile.person.primaryNameEnglish}</p>
            )}
            <p className="break-words text-xs font-medium text-slate-700">
              {roleSummary}
              {(profile?.phoneNumber || user?.phoneNumber) && (
                <>
                  {' '}
                  · <span className="font-mono text-slate-600">{profile?.phoneNumber || user?.phoneNumber}</span>
                </>
              )}
            </p>
            <div className="flex flex-wrap items-center gap-2 pt-0.5">
              <Badge variant={verifiedMember ? 'success' : 'warning'}>
                {verifiedMember
                  ? 'Verified family member'
                  : 'Not linked to a family record yet'}
              </Badge>
              {!verifiedMember && (
                <Link href="/claims" className="inline-flex min-h-[44px] items-center text-xs font-medium text-maroon-700 hover:underline sm:min-h-0">
                  View claims
                </Link>
              )}
            </div>
            <IdWithCopy id={user?.id} label="Account ID" className="pt-1" />
          </div>
        </CardContent>
      </Card>

      {accessToken && user?.id && (
        <ProfilePhoto key={user.id} token={accessToken} owner={user.id} initialAsset={profile?.avatarAssetId} />
      )}

      {/* Personal Details */}
      <Card>
        <CardHeader>
          <CardTitle>Personal details</CardTitle>
          <CardDescription>
            Update your occupation, education, biography, and current address.
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
            <Field label="Current address" htmlFor="profile-address">
              <Input
                id="profile-address"
                value={profileForm.currentAddress || ''}
                onChange={(e) => setProfileForm({ ...profileForm, currentAddress: e.target.value })}
                placeholder="e.g. Pokhara-15, Kaski"
              />
            </Field>

            <Field label="Occupation" htmlFor="profile-occupation">
              <Input
                id="profile-occupation"
                value={profileForm.occupation || ''}
                onChange={(e) => setProfileForm({ ...profileForm, occupation: e.target.value })}
                placeholder="e.g. Engineer, Educator, Farmer"
              />
            </Field>

            <Field label="Education" htmlFor="profile-education">
              <Input
                id="profile-education"
                value={profileForm.education || ''}
                onChange={(e) => setProfileForm({ ...profileForm, education: e.target.value })}
                placeholder="e.g. Master of Science (M.Sc.)"
              />
            </Field>

            <div className="md:col-span-2">
              <Field label="Biography" htmlFor="profile-bio">
                <Textarea
                  id="profile-bio"
                  value={profileForm.biography || ''}
                  onChange={(e) => setProfileForm({ ...profileForm, biography: e.target.value })}
                  rows={3}
                  placeholder="Write a brief introduction or note..."
                />
              </Field>
            </div>
          </div>

          <div className="flex justify-end">
            <Button variant="primary" size="sm" onClick={() => void saveProfile()} disabled={saving}>
              Save profile
            </Button>
          </div>
        </CardContent>
      </Card>

      {/* Privacy Controls */}
      <Card>
        <CardHeader>
          <CardTitle>Privacy scope</CardTitle>
          <CardDescription>
            Choose who can view your profile details, phone number, and address.
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          <div className="grid grid-cols-1 gap-4 md:grid-cols-3">
            <Field label="Profile visibility" htmlFor="privacy-profile">
              <Select
                id="privacy-profile"
                value={privacy.profileVisibility}
                onChange={(e) =>
                  setPrivacy({ ...privacy, profileVisibility: e.target.value as VisibilityScope })
                }
              >
                {profile?.privacySettings?.profileVisibility === 'PUBLIC' && <option value="PUBLIC">Public</option>}
                <option value="VERIFIED_COMMUNITY">Verified community</option>
                <option value="IMMEDIATE_FAMILY">Immediate family</option>
                <option value="PRIVATE">Private</option>
              </Select>
            </Field>

            <Field label="Contact phone" htmlFor="privacy-contact">
              <Select
                id="privacy-contact"
                value={privacy.contactVisibility}
                onChange={(e) =>
                  setPrivacy({ ...privacy, contactVisibility: e.target.value as VisibilityScope })
                }
              >
                {profile?.privacySettings?.contactVisibility === 'PUBLIC' && <option value="PUBLIC">Public</option>}
                <option value="VERIFIED_COMMUNITY">Verified community</option>
                <option value="IMMEDIATE_FAMILY">Immediate family</option>
                <option value="PRIVATE">Private</option>
              </Select>
            </Field>

            <Field label="Address visibility" htmlFor="privacy-address">
              <Select
                id="privacy-address"
                value={privacy.addressVisibility}
                onChange={(e) =>
                  setPrivacy({ ...privacy, addressVisibility: e.target.value as VisibilityScope })
                }
              >
                {profile?.privacySettings?.addressVisibility === 'PUBLIC' && <option value="PUBLIC">Public</option>}
                <option value="VERIFIED_COMMUNITY">Verified community</option>
                <option value="IMMEDIATE_FAMILY">Immediate family</option>
                <option value="PRIVATE">Private</option>
              </Select>
            </Field>
          </div>

          <div className="flex justify-end">
            <Button variant="primary" size="sm" onClick={() => void savePrivacy()} disabled={saving}>
              Save privacy
            </Button>
          </div>
        </CardContent>
      </Card>

      {/* Notification Preferences */}
      <Card>
        <CardHeader>
          <CardTitle>Notification channels</CardTitle>
          <CardDescription>Choose which channels deliver alerts to your account.</CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          <div className="grid grid-cols-1 gap-3 md:grid-cols-2 text-xs">
            <label className="flex min-h-[44px] cursor-pointer items-start gap-3 rounded-lg border border-slate-200 bg-slate-50 p-3">
              <input
                type="checkbox"
                checked={preferences.pushEnabled}
                onChange={(e) => setPreferences({ ...preferences, pushEnabled: e.target.checked })}
                className="mt-0.5"
              />
              <div>
                <div className="font-semibold text-slate-900">Push notifications</div>
                <div className="text-slate-600">Receive immediate alerts in the app.</div>
              </div>
            </label>

            <label className="flex min-h-[44px] cursor-pointer items-start gap-3 rounded-lg border border-slate-200 bg-slate-50 p-3">
              <input
                type="checkbox"
                checked={preferences.smsEnabled}
                onChange={(e) => setPreferences({ ...preferences, smsEnabled: e.target.checked })}
                className="mt-0.5"
              />
              <div>
                <div className="font-semibold text-slate-900">SMS notifications</div>
                <div className="text-slate-600">Receive important claim and family alerts by SMS.</div>
              </div>
            </label>

            <label className="flex min-h-[44px] cursor-pointer items-start gap-3 rounded-lg border border-slate-200 bg-slate-50 p-3">
              <input
                type="checkbox"
                checked={preferences.juthoAlertsEnabled}
                onChange={(e) =>
                  setPreferences({ ...preferences, juthoAlertsEnabled: e.target.checked })
                }
                className="mt-0.5"
              />
              <div>
                <div className="font-semibold text-slate-900">Jutho alerts</div>
                <div className="text-slate-600">
                  Receive observance notices based on approved rules.
                </div>
              </div>
            </label>

            <label className="flex min-h-[44px] cursor-pointer items-start gap-3 rounded-lg border border-slate-200 bg-slate-50 p-3">
              <input
                type="checkbox"
                checked={preferences.familyEventsEnabled}
                onChange={(e) =>
                  setPreferences({ ...preferences, familyEventsEnabled: e.target.checked })
                }
                className="mt-0.5"
              />
              <div>
                <div className="font-semibold text-slate-900">Calendar events</div>
                <div className="text-slate-600">Receive invitations for family gatherings.</div>
              </div>
            </label>
          </div>

          <div className="flex justify-end">
            <Button
              variant="primary"
              size="sm"
              onClick={() => void savePreferences()}
              disabled={saving}
            >
              Save preferences
            </Button>
          </div>
        </CardContent>
      </Card>
    </PageContainer>
  );
}
