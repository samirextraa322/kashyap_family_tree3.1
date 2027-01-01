import { installDrain } from './platform/runtime/drain';
import { ChatGateway } from './modules/chat';
import { NestExpressApplication } from '@nestjs/platform-express';
import { NestFactory } from '@nestjs/core';
import { AppModule } from './app.module';
import { cookieOriginMiddleware, unknownOriginMiddleware } from './security/cookie-origin.middleware';
import { ValidationPipe, Logger } from '@nestjs/common';
import { DocumentBuilder, SwaggerModule } from '@nestjs/swagger';
import { loadAppConfig } from './platform/config/app-config';
import { apiDocsEnabled } from './platform/config/api-docs';
import { processRole } from './platform/runtime/process-role';
import { requestQueryBudget } from './database/request-query-budget';
import { applyRequestParsers, originAllowed } from './platform/security/request-settings';
import { applyHttpSecurity } from './platform/security/http-security';

async function bootstrap() {
  const logger = new Logger('Bootstrap');
  if (processRole() === 'worker') {
    throw new Error('ROLE=worker must start main.worker.js, not the HTTP server');
  }
  const app = await NestFactory.create<NestExpressApplication>(AppModule, { bodyParser: false });
  const appConfig = loadAppConfig();
  applyHttpSecurity(app, appConfig);
  installDrain(app, { http: app.getHttpServer(), sockets: () => app.get(ChatGateway).drain() });
  applyRequestParsers(app);
  app.use(requestQueryBudget);
  const isOriginAllowed = (origin: string | undefined): boolean => originAllowed(origin, appConfig);

  // Reject cookie mutations before CORS can turn an untrusted origin into a generic error.
  app.use(cookieOriginMiddleware(isOriginAllowed));
  app.use(unknownOriginMiddleware(isOriginAllowed));

  app.enableCors({
    origin: (origin, callback) => {
      if (isOriginAllowed(origin)) {
        return callback(null, true);
      }
      // Already refused above; never an error.
      return callback(null, false);
    },
    methods: 'GET,HEAD,PUT,PATCH,POST,DELETE',
    credentials: true,
  });

  app.useGlobalPipes(
    new ValidationPipe({
      whitelist: true,
      transform: true,
      forbidNonWhitelisted: true,
    }),
  );

  // OpenAPI Documentation per ADR-007
  const docs = apiDocsEnabled(appConfig.nodeEnv);
  const config = new DocumentBuilder()
    .setTitle('Bansaj API')
    .setDescription('Official REST API specification for Bansaj Platform')
    .setVersion('1.0.0')
    .addBearerAuth()
    .build();

  if (docs) SwaggerModule.setup('api/docs', app, SwaggerModule.createDocument(app, config));

  const port = appConfig.port;
  await app.listen(port);
  logger.log(`🚀 Bansaj API running on port ${port} (role=${appConfig.role}${docs ? '; Swagger docs at /api/docs' : ''})`);
}
bootstrap();
