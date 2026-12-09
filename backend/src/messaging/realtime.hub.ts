import { Injectable, Logger } from '@nestjs/common';
import { OnGatewayConnection, WebSocketGateway, WebSocketServer } from '@nestjs/websockets';
import type { Server, Socket } from 'socket.io';
import { AuthGuard } from '../auth/auth.guard';

/**
 * Realtime channel. Each authenticated socket joins its private room `user:<id>`.
 * Events carry identifiers only; clients fetch content over the authorised REST API,
 * so no clinical text travels through the socket layer.
 */
@Injectable()
@WebSocketGateway({ path: '/ws', cors: { origin: true } })
export class RealtimeHub implements OnGatewayConnection {
  private readonly logger = new Logger('Realtime');
  @WebSocketServer() server?: Server;

  constructor(private readonly guard: AuthGuard) {}

  async handleConnection(socket: Socket) {
    try {
      const token = (socket.handshake.auth?.token as string | undefined) ?? '';
      const user = await this.guard.resolve(token);
      await socket.join(`user:${user.id}`);
      socket.emit('ready', { userId: user.id });
    } catch {
      socket.emit('error', { code: 'AUTH_REQUIRED' });
      socket.disconnect(true);
    }
  }

  emitToUser(userId: string, event: string, payload: Record<string, unknown>) {
    try {
      this.server?.to(`user:${userId}`).emit(event, payload);
    } catch (e) {
      this.logger.warn(`emit failed: ${(e as Error).message}`);
    }
  }
}
