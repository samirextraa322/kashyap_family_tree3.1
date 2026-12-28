import {AuthController} from '../src/modules/auth/auth.controller';
import {AuthService} from '../src/modules/auth/auth.service';
import {JwtService} from '@nestjs/jwt';
import {SessionRepository} from '../src/database/repositories/session.repository';
import {registerFamilySqlPolicy} from '../src/common/family/request-place';
import type {AuthenticatedUser} from '../src/modules/auth';
import {Request,Response} from 'express';
import {VerifyOtpDto,RefreshTokenDto,LogoutDto,Role} from '@kashyap/contracts';
describe.each([false,true])('T15 released transport bodies, switch %s',enabled=>{
 it('preserves mobile deviceInfo, native rotation, mobile logout and cookie-only portal logout',async()=>{
  const unregister=registerFamilySqlPolicy(()=>enabled);
  const verifyOtp=jest.fn().mockResolvedValue({accessToken:'fictional'});
  const refreshToken=jest.fn().mockResolvedValue({accessToken:'fictional'});
  const logout=jest.fn().mockResolvedValue({success:true});
  const assignUserRole=jest.fn().mockResolvedValue({});const revokeUserRole=jest.fn().mockResolvedValue({success:true});
  const controller=new AuthController({verifyOtp,refreshToken,logout,assignUserRole,revokeUserRole} as unknown as AuthService,{} as JwtService,{} as SessionRepository);
  const req={ip:'127.0.0.1',headers:{},cookies:{refreshToken:'fictional-cookie'}} as unknown as Request;
  const res={clearCookie:jest.fn()} as unknown as Response;
  try{
   const verify={otpSessionId:'11111111-1111-4111-8111-111111111111',code:'000000',deviceInfo:{deviceId:'mobile-123',platform:'android',appVersion:'1.0.0'},legacyExtra:'ignored'};
   await controller.verifyOtpNative(verify as VerifyOtpDto,req);expect(verifyOtp.mock.calls[0][0]).toEqual(verify);
   const rotation={refreshToken:'fictional-refresh',nextRefreshToken:'a'.repeat(64),legacyExtra:'ignored'};
   await controller.refreshTokenNative(rotation as RefreshTokenDto,req);expect(refreshToken.mock.calls[0][0]).toEqual({refreshToken:rotation.refreshToken,nextRefreshToken:rotation.nextRefreshToken});
   await controller.logout({refreshToken:'fictional-refresh',legacyExtra:'ignored'} as LogoutDto,{...req,cookies:{}} as Request,res);
   expect(logout.mock.calls[0][0]).toEqual({refreshToken:'fictional-refresh'});
   await controller.logout({} as LogoutDto,req,res);expect(logout).toHaveBeenCalledTimes(2);expect(logout.mock.calls[1][0]).toEqual({refreshToken:'fictional-cookie'});
   const actor={id:'fictional-actor',roles:[Role.BRANCH_ADMIN]} as AuthenticatedUser;
   const role={userId:'11111111-1111-4111-8111-111111111111',role:Role.BRANCH_ADMIN,branchId:'22222222-2222-4222-8222-222222222222'};
   await controller.assignRole(actor,role);await controller.revokeRole(actor,role);expect(assignUserRole.mock.calls[0]).toEqual([actor.id,actor.roles,role.userId,role.role,role.branchId]);
  }finally{unregister();}
 });
});
