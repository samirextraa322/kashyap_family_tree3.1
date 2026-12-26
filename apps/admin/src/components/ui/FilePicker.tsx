'use client';

import React, { useRef, useState } from 'react';
import { FileText, Upload, X } from 'lucide-react';
import { cn } from '../../lib/format';
import { Button } from './Button';

export interface FilePickerProps {
  id: string;
  accept?: string;
  disabled?: boolean;
  label?: string;
  helperText?: string;
  fileName?: string;
  fileSize?: number;
  multiple?: boolean;
  ariaLabel?: string;
  onChange: (event: React.ChangeEvent<HTMLInputElement>) => void;
  onClear?: () => void;
  className?: string;
}

function formatBytes(bytes?: number): string {
  if (!bytes || bytes <= 0) return '';
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

export function FilePicker({
  id,
  accept,
  disabled,
  label = 'Choose file',
  helperText,
  fileName,
  fileSize,
  multiple,
  ariaLabel,
  onChange,
  onClear,
  className,
}: FilePickerProps) {
  const inputRef = useRef<HTMLInputElement>(null);
  const [internalName, setInternalName] = useState('');
  const [internalSize, setInternalSize] = useState<number | undefined>(undefined);

  const displayedName = fileName ?? internalName;
  const displayedSize = fileSize ?? internalSize;

  const handleChange = (event: React.ChangeEvent<HTMLInputElement>) => {
    const files = event.target.files;
    if (files && files.length > 0) {
      setInternalName(
        files.length === 1 ? files[0].name : `${files.length} files selected`,
      );
      setInternalSize(files.length === 1 ? files[0].size : undefined);
    } else {
      setInternalName('');
      setInternalSize(undefined);
    }
    onChange(event);
  };

  const handleClear = () => {
    if (inputRef.current) inputRef.current.value = '';
    setInternalName('');
    setInternalSize(undefined);
    onClear?.();
  };

  return (
    <div
      className={cn(
        'flex flex-col gap-2 rounded-[16px] border border-dashed border-[#E2D5BC] bg-[#FAF8F5] p-3.5 sm:flex-row sm:items-center sm:justify-between',
        disabled && 'opacity-60',
        className,
      )}
    >
      <input
        ref={inputRef}
        id={id}
        type="file"
        aria-label={ariaLabel}
        accept={accept}
        multiple={multiple}
        disabled={disabled}
        onChange={handleChange}
        className="sr-only"
      />
      <div className="flex min-w-0 items-center gap-3">
        <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-white text-[#574D44] shadow-warm">
          {displayedName ? (
            <FileText className="h-4 w-4 text-[#A8182D]" strokeWidth={1.65} aria-hidden="true" />
          ) : (
            <Upload className="h-4 w-4" strokeWidth={1.65} aria-hidden="true" />
          )}
        </div>
        <div className="min-w-0">
          <p className="break-words text-sm font-medium text-[#1F1A17] sm:truncate">
            {displayedName || 'No file selected'}
          </p>
          <p className="text-xs text-[#6B5F54]">
            {displayedSize ? formatBytes(displayedSize) : helperText || (accept ? `Accepted: ${accept}` : 'Select a file from your device')}
          </p>
        </div>
      </div>

      <div className="flex shrink-0 items-center gap-2">
        {displayedName && onClear && (
          <Button variant="ghost" size="sm" onClick={handleClear} disabled={disabled} aria-label="Remove selected file">
            <X className="h-3.5 w-3.5" strokeWidth={1.65} aria-hidden="true" />
            <span>Remove</span>
          </Button>
        )}
        <label
          htmlFor={id}
          className={cn(
            'inline-flex min-h-[44px] cursor-pointer items-center justify-center rounded-full border border-[#E2D5BC] bg-white px-4 py-2 text-xs font-semibold text-[#3D352E] hover:bg-[#F3F0EB] sm:min-h-[34px] sm:py-1.5',
            disabled && 'pointer-events-none opacity-50',
          )}
        >
          {label}
        </label>
      </div>
    </div>
  );
}
