import { setRequestPlace, setRequestPlaceless } from '../../../common/family/request-place';
import { APP_CONFIG, AppConfig, severalFamiliesEnabled } from '../../../platform/config/app-config';
import { accountContextOnly, wholeAppRequest, readFamilyContext } from '../family-context';
import { MfaService } from '../mfa.service';
import { Injectable, UnauthorizedException, ForbiddenException, Inject, Optional } from '@nestjs/common';
import { PassportStrategy } from '@nestjs/passport';
import { ExtractJwt, Strategy } from 'passport-jwt';
import { UserRepository } from '../../../database/repositories/user.repository';
import { SessionRepository } from '../../../database/repositories/session.repository';
import { ErrorCode, Role } from '@kashyap/contracts';
import { getJwtSecret, JWT_ISSUER, JWT_AUDIENCE, JWT_ALGORITHM } from '../auth.constants';
import { privilegedSessionExpired } from '../privileged-session.policy';
import { UserRoleAssignment } from '../decorators/current-user.decorator';
import { DatabaseService } from '../../../database/database.service';
import { wallRequest } from '../family-wall';
import { enforceHalfApprovedWall } from '../half-approved-wall';
import { readSignin, rememberSignin } from '../request-signin';
import { authorityRoles } from '../../../common/authority/may-administer';

export interface JwtPayload {
  sub: string;
  sid: string;
  phoneNumber: string;
  tokenType: 'access';
  roles: Role[];
  branchIds: string[];
  iss?: string;
  aud?: string;
  iat?: number;
  exp?: number;
}

@Injectable()
export class JwtStrategy extends PassportStrategy(Strategy, 'jwt') {
  constructor(
    private readonly userRepo: UserRepository,
    private readonly sessionRepo: SessionRepository,
    private readonly mfa: MfaService,
    private readonly db: DatabaseService,
    @Optional() @Inject(APP_CONFIG) private readonly config?: AppConfig,
  ) {
    super({
      passReqToCallback: true,
      jwtFromRequest: ExtractJwt.fromAuthHeaderAsBearerToken(),
      ignoreExpiration: false,
      secretOrKey: getJwtSecret(),
      issuer: JWT_ISSUER,
      audience: JWT_AUDIENCE,
      algorithms: [JWT_ALGORITHM],
    });
  }

  async validate(requestOrPayload: any, suppliedPayload?: JwtPayload) {
    const payload: JwtPayload = suppliedPayload || requestOrPayload;
    const request = suppliedPayload ? requestOrPayload : undefined;
    if (!payload.sub) {
      throw new UnauthorizedException({
        errorCode: ErrorCode.UNAUTHORIZED,
        message: 'Malformed token: missing subject identifier',
      });
    }

    if (payload.tokenType !== 'access') {
      throw new UnauthorizedException({
        errorCode: ErrorCode.UNAUTHORIZED,
        message: 'Invalid token type: expected access token',
      });
    }

    if (!payload.sid) {
      throw new UnauthorizedException({
        errorCode: ErrorCode.UNAUTHORIZED,
        message: 'Malformed token: missing session identifier',
      });
    }

    // A fresh statement snapshot: no authority or session state survives this request.
    const signin = await readSignin(this.db, payload.sub, payload.sid, severalFamiliesEnabled(this.config) && request && !accountContextOnly(request) ? request : undefined);
    const { user, session, roleRecords, factor, anyPrivate } = signin;
    // 1. Verify user exists and check active status in database (AUTH-FR-010)
    if (!user) {
      throw new UnauthorizedException({
        errorCode: ErrorCode.UNAUTHORIZED,
        message: 'User account not found',
      });
    }

    if (user.is_suspended) {
      throw new ForbiddenException({
        errorCode: ErrorCode.ACCOUNT_SUSPENDED,
        message: user.suspension_reason || 'Account has been suspended.',
      });
    }

    if (!user.is_active || user.deleted_at) {
      // Closed and signed out together, as after a wrong join by QR code: the phone goes back to its first page.
      if (session?.revoked_at) {
        throw new UnauthorizedException({ errorCode: ErrorCode.SESSION_EXPIRED, message: 'Session expired or revoked' });
      }
      throw new ForbiddenException({
        errorCode: ErrorCode.ACCOUNT_DELETED,
        message: 'Account has been deactivated.',
      });
    }

    // 2. Validate persistent session state in PostgreSQL (Real-time server-side revocation)
    if (!session || session.revoked_at !== null || new Date() > session.expires_at) {
      throw new UnauthorizedException({
        errorCode: ErrorCode.SESSION_EXPIRED,
        message: 'Session has been revoked or expired. Please log in again.',
      });
    }

    if (session.user_id !== payload.sub) {
      throw new UnauthorizedException({
        errorCode: ErrorCode.UNAUTHORIZED,
        message: 'Token subject does not match persistent session owner.',
      });
    }

    const wholeApp = severalFamiliesEnabled(this.config) && !!request && wholeAppRequest(request, roleRecords.map((r) => r.role));
    const familyContext = severalFamiliesEnabled(this.config) && request && !accountContextOnly(request) && !wholeApp
      ? await readFamilyContext(this.db, user.id, request, signin.places) : undefined;

    if (familyContext) setRequestPlace(familyContext);
    // No family to choose: a whole-app page, or an account that never had a place. Somebody whose membership ended
    // has a history and gets neither, so every family read stays refused to them.
    else if (wholeApp || (severalFamiliesEnabled(this.config) && request && !accountContextOnly(request)
      && signin.places?.[0]?.has_history === false)) setRequestPlaceless();

    // 3. Derive permissions STRICTLY from current database assignments.
    // An empty role result must NEVER fall back to old JWT claims!
    const roles: Role[] = familyContext?.roles ?? roleRecords.map((r) => r.role);
    const roleAssignments: UserRoleAssignment[] = familyContext?.roleAssignments ?? roleRecords.map((r) => ({
      role: r.role,
      branchId: r.branch_id,
      ...(r.family_id ? { familyId: r.family_id } : {}),
    }));
    // A family's own admin rows ask for no authenticator and end no session early.
    const authority = authorityRoles({
      roles: roleRecords.map((r) => r.role),
      roleAssignments: roleRecords.map((r) => ({ role: r.role, familyId: r.family_id })),
    });
    if (privilegedSessionExpired(authority, session.authenticated_at)) {
      await this.sessionRepo.revokeSession(session.id);
      throw new UnauthorizedException({
        errorCode: ErrorCode.SESSION_EXPIRED,
        message: 'Privileged session requires fresh authentication. Please log in again.',
      });
    }
    await this.mfa.enforce(user.id, session, authority, request?.method, request?.originalUrl || request?.url, factor);
    const branchIds = familyContext?.branchIds ?? roleRecords.map((r) => r.branch_id).filter((b): b is string => b !== null);

    // Global fail-closed wall for pure Stage 1 (half-approved) accounts (half-approved-wall.ts).
    await enforceHalfApprovedWall(this.db, user.id, user.person_id ?? null, roles, request, signin);

    // Ids of another family's records name nothing from here on (family-wall.ts).
    if (request) await wallRequest(this.db, user.id, request, anyPrivate);

    const actor = {
      id: user.id,
      phoneNumber: user.phone_number || '',
      roles,
      branchIds,
      roleAssignments,
      sessionId: session.id,
      personId: familyContext ? familyContext.personId ?? undefined : user.person_id || undefined,
      ...(familyContext ? { familyContext } : {}),
    };
    rememberSignin(actor, signin);
    return actor;
  }
}
