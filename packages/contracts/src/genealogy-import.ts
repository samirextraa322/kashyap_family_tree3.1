/** Versioned, source-preserving staging only; promotion requires separate release gates. */
export interface GenealogyImportPerson {
 sourceId:string; nameNepali:string; nameEnglish?:string; gender:string; livingStatus:string;
 generation:number|null; sourceRef:string; consent:string; verification:string; visibility:string;
 targetPersonId?:string;
 sourceMetadata?:{branchSourceId?:string;birthPlace?:string;currentDistrict?:string;currentMunicipality?:string;currentWard?:string;country?:string;occupation?:string;education?:string;gotra?:string;lineageNotes?:string;profilePhotoRef?:string;consentDate?:string;createdBy?:string;createdDate?:string;lastUpdated?:string;dataSteward?:string;restrictionReason?:string};
 sourceNames?:{givenNepali?:string;middleNepali?:string;familyNepali?:string;givenEnglish?:string;middleEnglish?:string;familyEnglish?:string;knownAs?:string};
 birth?:{value:string;calendar:string;precision:string}; death?:{value:string;calendar:string;precision:string};
}
export interface GenealogyImportParent {
 sourceId:string;parentSourceId:string;childSourceId:string;type:string;sourceRef:string;verification:string;
 sourceDetails?:{parentRole?:string;legalStatus?:string;startDate?:string;startCalendar?:string;endDate?:string;endCalendar?:string;certainty?:string;relationshipStatus?:string;visibility?:string;proposedBy?:string;reviewedBy?:string;reviewDate?:string;notes?:string};
}
export interface GenealogyImportEvidence {
 sourceId:string;sourceType:string;description:string;recordedDate:string;reliability:string;permission:string;accessClass:string;recordedBy:string;reviewStatus:string;
 custodian?:string;sourceDate?:string;language?:string;repository?:string;fileReference?:string;url?:string;relatedBranchId?:string;reviewedBy?:string;notes?:string;
}
export interface GenealogyImportUnion {
 sourceId:string;partner1SourceId:string;partner2SourceId:string;unionType:string;status:string;sourceRef:string;visibility:string;
 startDate?:string;startCalendar?:string;startPrecision?:string;endDate?:string;endCalendar?:string;endPrecision?:string;
 ceremonyPlace?:string;registrationRef?:string;consentLegalReview?:string;proposedBy?:string;reviewedBy?:string;notes?:string;
}
export interface GenealogyImportClaim {
 sourceId:string;entityType:string;entitySourceId:string;fieldOrRelationship:string;riskLevel:string;visibility:string;status:string;
 claimA?:string;claimASourceRef?:string;claimB?:string;claimBSourceRef?:string;assignedAuthority?:string;decision?:string;decisionEvidenceRef?:string;decisionDate?:string;appealStatus?:string;auditNotes?:string;
}
export interface GenealogyImportBranch {
 sourceId:string;nameNepali:string;status:string;nameEnglish?:string;parentSourceId?:string;historicalOrigin?:string;district?:string;municipality?:string;ward?:string;authorityPersonSourceId?:string;authorityRole?:string;sourceRef?:string;approvedBy?:string;approvalDate?:string;
}
export interface GenealogyImportResidence {
 sourceId:string;personSourceId:string;residenceType:string;country:string;current:string;visibility:string;sourceRef:string;
 province?:string;district?:string;municipality?:string;ward?:string;locality?:string;exactAddress?:string;latitude?:string;longitude?:string;startDate?:string;endDate?:string;
}
export interface GenealogyImportPrivateContact {
 sourceId:string;personSourceId:string;contactType:string;contactValue:string;primary:string;verified:string;consentStatus:string;accessClass:string;
 verificationDate?:string;consentDate?:string;retentionReviewDate?:string;notes?:string;
}
export interface GenealogyImportPayload { schemaVersion:1;datasetKey:string;branchId:string;sourceDescription:string;persons:GenealogyImportPerson[];parentLinks:GenealogyImportParent[];evidenceSources?:GenealogyImportEvidence[];unions?:GenealogyImportUnion[];claims?:GenealogyImportClaim[];branches?:GenealogyImportBranch[];residences?:GenealogyImportResidence[];privateContacts?:GenealogyImportPrivateContact[]; }
export interface GenealogyImportIssue {entity:'BATCH'|'PERSON'|'PARENT_LINK'|'SOURCE'|'UNION'|'CLAIM'|'BRANCH'|'RESIDENCE'|'PRIVATE_CONTACT';sourceId:string;code:string;}
export type GenealogyImportMatchDecisionValue='SAME'|'DIFFERENT';
/** Stored in immutable reports with IDs and decisions only — never names. */
export interface GenealogyImportReportDuplicateMatch {
 sourceId:string;candidateIds:string[];decision:GenealogyImportMatchDecisionValue|null;targetPersonId:string|null;
}
/** Returned by the live duplicate-comparison endpoint for authorized admins only. */
export interface GenealogyImportDuplicateCandidate {
 personId:string;nameNepali:string|null;nameEnglish:string|null;birthYearBs:number|null;birthYearAd:number|null;
 livingStatus:string;gender:string;parentNames:string[];isClaimed:boolean;
}
export interface GenealogyImportDuplicateSourceRow {
 sourceId:string;nameNepali:string;nameEnglish:string|null;birthYearBs:number|null;birthDateBs:string|null;
 birthDateAd:string|null;gender:string;livingStatus:string;parentNames:string[];notes:string|null;
}
export interface GenealogyImportDuplicateMatch {
 sourceId:string;sourceRow:GenealogyImportDuplicateSourceRow;candidates:GenealogyImportDuplicateCandidate[];
 decision:GenealogyImportMatchDecisionValue|null;selectedTargetPersonId:string|null;decidedBy:string|null;decidedAt:string|null;
}
export interface GenealogyImportMatchDecision {
 sourceId:string;decision:GenealogyImportMatchDecisionValue;targetPersonId:string|null;decidedBy:string;decidedAt:string;
}
export interface GenealogyImportMatchDecisionRequest {
 sourceHash:string;decisions:Array<{sourceId:string;decision:GenealogyImportMatchDecisionValue;targetPersonId?:string|null}>;
}
export interface GenealogyImportReport {
 peerBatches?:{id:string;sourceHash:string}[];
 validatorVersion:string;sourceHash:string;persons:number;parentLinks:number;mappedTargets:number;unmappedPersons:number;
 duplicateCandidatePersons:number;issues:GenealogyImportIssue[];validationPassed:boolean;promotionAllowed:boolean;gates:string[];
 duplicateMatches?:GenealogyImportReportDuplicateMatch[];decisionsHash?:string;
}
export interface GenealogyImportRun {id:string;sequence:number;createdAt:string;actorId:string;reason:string;report:GenealogyImportReport;}
export interface GenealogyImportBatch {id:string;datasetKey:string;branchId:string;sourceHash:string;sourceDescription:string;createdAt:string;createdBy:string;persons:number;parentLinks:number;}
export interface GenealogyImportDetail extends GenealogyImportBatch {payload:GenealogyImportPayload;runs:GenealogyImportRun[];}

/** R1-3 promotion workflow. First step: Branch Admin of the branch, or a Super Admin; second step: a different Super Admin. */
export type GenealogyImportPromotionState='NOT_STARTED'|'STEWARD_REVIEWED'|'APPROVED'|'PROMOTED'|'ROLLED_BACK';
export interface GenealogyImportPromotionStatus {
 batchId:string;state:GenealogyImportPromotionState;
 /** True only when the latest report passed, the steward and a different Super Admin approved it, and the switch is on. */
 promotionAllowed:boolean;
 reviewedRunId:string|null;stewardId:string|null;stewardAt:string|null;approverId:string|null;approvedAt:string|null;
 promotedAt:string|null;rollbackDeadline:string|null;rolledBackAt:string|null;
 decisionsCount?:number;sameDecisionsCount?:number;differentDecisionsCount?:number;unresolvedDuplicatesCount?:number;
}
export interface GenealogyImportReviewRequest {sourceHash:string;}
export interface GenealogyImportApproveRequest {sourceHash:string;}
export interface GenealogyImportPromoteRequest {sourceHash:string;}
export interface GenealogyImportRollbackRequest {sourceHash:string;reason:string;}
export interface GenealogyImportPromotionResult {batchId:string;state:'PROMOTED';createdPersons:number;mappedTargets:number;createdParentLinks:number;createdSpouseLinks:number;rollbackDeadline:string;}
export interface GenealogyImportRollbackResult {batchId:string;state:'ROLLED_BACK';archivedPersons:number;removedParentLinks:number;removedSpouseLinks:number;}
/** Counts only, never names or identifiers. */
export interface GenealogyImportRollbackBlockers {claimedPersons:number;profileClaims:number;linkInvitations:number;linkRequests:number;laterEdges:number;eventReferences:number;follows:number;}
