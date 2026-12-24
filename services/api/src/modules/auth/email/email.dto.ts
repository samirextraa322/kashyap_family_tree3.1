import { Transform, Type } from 'class-transformer';
import { IsEmail, IsIn, IsOptional, IsString, IsUUID, Matches, MaxLength, ValidateNested } from 'class-validator';

export class RequestEmailOtpDto {
  @Transform(({ value }) => typeof value === 'string' ? value.trim().toLowerCase() : value)
  @IsEmail()
  @MaxLength(254)
  email!: string;
}

class EmailDeviceInfoDto {
  @IsString()
  @MaxLength(128)
  deviceId!: string;

  @IsIn(['android', 'ios', 'web'])
  platform!: 'android' | 'ios' | 'web';

  @IsString()
  @MaxLength(64)
  appVersion!: string;
}

export class VerifyEmailOtpDto {
  @IsUUID('4')
  otpSessionId!: string;

  @IsString()
  @Matches(/^[0-9]{6}$/)
  code!: string;

  @IsOptional()
  @ValidateNested()
  @Type(() => EmailDeviceInfoDto)
  deviceInfo?: EmailDeviceInfoDto;
}

export class PasswordLoginDto {
  @Transform(({ value }) => typeof value === 'string' ? value.trim().toLowerCase() : value)
  @IsEmail({}, { message: 'Enter a valid email address' })
  @MaxLength(254, { message: 'Enter a valid email address' })
  email!: string;

  @IsString({ message: 'Enter a valid password' })
  @MaxLength(128, { message: 'Password must be at most 128 characters' })
  password!: string;

  @IsOptional()
  @ValidateNested()
  @Type(() => EmailDeviceInfoDto)
  deviceInfo?: EmailDeviceInfoDto;
}

export class SetEmailPasswordDto {
  @IsString({ message: 'Enter a valid password' })
  @MaxLength(128, { message: 'Password must be at most 128 characters' })
  password!: string;

  @IsOptional()
  @IsString({ message: 'Enter a valid password' })
  @MaxLength(128, { message: 'Password must be at most 128 characters' })
  currentPassword?: string;
}
