import { Body, Controller, Get, Param, ParseUUIDPipe, Patch, Post, Put, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { StoreOrderStatus } from '@prisma/client';
import { Type } from 'class-transformer';
import { ArrayMaxSize, ArrayMinSize, IsArray, IsBoolean, IsEnum, IsIn, IsInt, IsOptional, IsString, IsUUID, Length, Max, MaxLength, Min, ValidateNested } from 'class-validator';
import { AuditService } from '../audit/audit.service';
import { AuthUser, CurrentUser, Err, Public } from '../common/http';
import { normalizeIraqiMobile } from '../common/iraq';
import { PrismaService } from '../common/prisma.service';
import { CryptoService } from '../common/crypto.service';
import { NotificationService } from '../notifications/notifications';

const STORE_TYPES = ['MEDICAL_SUPPLY', 'BABY_STORE'] as const;
const STAFF = ['ORG_OWNER', 'RECEPTIONIST'] as const;

class ProductDto {
  @IsString() @Length(2, 120) name: string;
  @IsOptional() @IsString() @MaxLength(80) brand?: string;
  @IsOptional() @IsString() @MaxLength(60) category?: string;
  @IsOptional() @IsString() @MaxLength(30) unit?: string;
  @IsInt() @Min(0) @Max(100_000_000) priceIqd: number;
  @IsOptional() @IsBoolean() inStock?: boolean;
  @IsOptional() @IsString() @MaxLength(500) description?: string;
  @IsOptional() @IsString() @MaxLength(40) ageRange?: string;
}
class ProductPatchDto {
  @IsOptional() @IsInt() @Min(0) @Max(100_000_000) priceIqd?: number;
  @IsOptional() @IsBoolean() inStock?: boolean;
  @IsOptional() @IsBoolean() active?: boolean;
  @IsOptional() @IsString() @Length(2, 120) name?: string;
}
class OrderItemDto {
  @IsUUID() productId: string;
  @IsInt() @Min(1) @Max(500) qty: number;
}
class OrderDto {
  @IsArray() @ArrayMinSize(1) @ArrayMaxSize(50) @ValidateNested({ each: true }) @Type(() => OrderItemDto) items: OrderItemDto[];
  @IsIn(['PICKUP', 'DELIVERY']) fulfilment: 'PICKUP' | 'DELIVERY';
  @IsOptional() @IsString() @MaxLength(300) address?: string;
  @IsString() @MaxLength(20) phone: string;
  @IsOptional() @IsString() @MaxLength(300) note?: string;
  @IsOptional() @IsUUID() buyerOrgId?: string;
  @IsOptional() @IsString() @MaxLength(80) idempotencyKey?: string;
}
class StatusDto {
  @IsEnum(StoreOrderStatus) status: StoreOrderStatus;
  @IsOptional() @IsString() @MaxLength(200) reason?: string;
}

/** Allowed moves for the shop; the buyer may only cancel while the order is still pending. */
const NEXT: Record<StoreOrderStatus, StoreOrderStatus[]> = {
  PENDING: ['CONFIRMED', 'CANCELLED'],
  CONFIRMED: ['READY', 'OUT_FOR_DELIVERY', 'CANCELLED'],
  READY: ['DELIVERED', 'OUT_FOR_DELIVERY', 'CANCELLED'],
  OUT_FOR_DELIVERY: ['DELIVERED', 'CANCELLED'],
  DELIVERED: [],
  CANCELLED: [],
};
const STATUS_AR: Record<StoreOrderStatus, string> = {
  PENDING: 'بانتظار التأكيد',
  CONFIRMED: 'تم تأكيد طلبك',
  READY: 'طلبك جاهز للاستلام',
  OUT_FOR_DELIVERY: 'طلبك في الطريق إليك',
  DELIVERED: 'تم التسليم',
  CANCELLED: 'أُلغي الطلب',
};

/**
 * Medical-supplies offices and baby-formula shops: product catalogue, availability,
 * orders from patients and clinics, cash on delivery or pickup.
 */
@ApiTags('stores')
@Controller()
export class StoresController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly notifications: NotificationService,
    private readonly crypto: CryptoService,
  ) {}

  @Public()
  @Get('public/stores/:orgId/products')
  async catalogue(@Param('orgId', ParseUUIDPipe) orgId: string, @Query('q') q?: string) {
    const org = await this.prisma.organization.findFirst({ where: { id: orgId, status: 'VERIFIED', type: { in: [...STORE_TYPES] } }, select: { id: true } });
    if (!org) throw Err.notFound();
    return this.prisma.storeProduct.findMany({
      where: { orgId, active: true, ...(q ? { OR: [{ name: { contains: q, mode: 'insensitive' } }, { brand: { contains: q, mode: 'insensitive' } }, { category: { contains: q, mode: 'insensitive' } }] } : {}) },
      orderBy: [{ inStock: 'desc' }, { category: 'asc' }, { name: 'asc' }],
      select: { id: true, name: true, brand: true, category: true, unit: true, priceIqd: true, inStock: true, description: true, ageRange: true },
    });
  }

  // ─────────────── shop staff ───────────────

  @Get('stores/:orgId/products')
  async myProducts(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string) {
    await this.requireStaff(user.id, orgId);
    return this.prisma.storeProduct.findMany({ where: { orgId }, orderBy: [{ active: 'desc' }, { name: 'asc' }] });
  }

  @Post('stores/:orgId/products')
  async addProduct(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string, @Body() dto: ProductDto) {
    await this.requireStaff(user.id, orgId);
    const p = await this.prisma.storeProduct.create({ data: { ...dto, orgId, inStock: dto.inStock ?? true } });
    await this.audit.record({ actorUserId: user.id, action: 'STORE_PRODUCT_ADD', resourceType: 'store_product', resourceId: p.id, orgId });
    return p;
  }

  @Patch('stores/products/:id')
  async patchProduct(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: ProductPatchDto) {
    const p = await this.prisma.storeProduct.findUnique({ where: { id } });
    if (!p) throw Err.notFound();
    await this.requireStaff(user.id, p.orgId);
    return this.prisma.storeProduct.update({ where: { id }, data: dto });
  }

  @Get('stores/:orgId/orders')
  async incoming(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string, @Query('status') status?: string) {
    await this.requireStaff(user.id, orgId);
    const open = ['PENDING', 'CONFIRMED', 'READY', 'OUT_FOR_DELIVERY'] as StoreOrderStatus[];
    const orders = await this.prisma.storeOrder.findMany({
      where: { orgId, ...(status === 'done' ? { status: { in: ['DELIVERED', 'CANCELLED'] as StoreOrderStatus[] } } : { status: { in: open } }) },
      orderBy: { createdAt: status === 'done' ? 'desc' : 'asc' },
      take: 200,
    });
    return this.withBuyers(orders);
  }

  @Patch('stores/orders/:id')
  async setStatus(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: StatusDto) {
    const o = await this.prisma.storeOrder.findUnique({ where: { id } });
    if (!o) throw Err.notFound();
    const isStaff = await this.isStaff(user.id, o.orgId);
    const isBuyer = o.buyerUserId === user.id;
    if (!isStaff && !isBuyer) throw Err.notFound();
    if (isBuyer && !isStaff && !(dto.status === 'CANCELLED' && o.status === 'PENDING')) throw Err.forbidden('BUYER_CAN_ONLY_CANCEL_PENDING');
    if (!NEXT[o.status].includes(dto.status)) throw Err.conflict('INVALID_TRANSITION', `${o.status} → ${dto.status}`);
    const moved = await this.prisma.storeOrder.updateMany({ where: { id, status: o.status }, data: { status: dto.status, cancelReason: dto.status === 'CANCELLED' ? dto.reason ?? null : undefined } });
    if (!moved.count) throw Err.conflict('ORDER_CHANGED');
    const store = await this.prisma.organization.findUniqueOrThrow({ where: { id: o.orgId }, select: { nameAr: true } });
    if (isStaff) {
      await this.notifications.notify(o.buyerUserId, 'STORE_ORDER_STATUS', `${STATUS_AR[dto.status]} — ${store.nameAr}`, `طلب رقم ${o.orderNumber}${dto.reason ? ` · ${dto.reason}` : ''}`, { storeOrderId: id });
    } else {
      await this.notifications.notifyMany(await this.staffIds(o.orgId), 'STORE_ORDER_CANCELLED', 'ألغى الزبون طلبه', `طلب رقم ${o.orderNumber}`, { storeOrderId: id });
    }
    await this.audit.record({ actorUserId: user.id, action: 'STORE_ORDER_STATUS', resourceType: 'store_order', resourceId: id, orgId: o.orgId, meta: { from: o.status, to: dto.status } });
    return this.prisma.storeOrder.findUniqueOrThrow({ where: { id } });
  }

  // ─────────────── buyers ───────────────

  @Post('stores/:orgId/orders')
  async order(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string, @Body() dto: OrderDto) {
    if (dto.idempotencyKey) {
      const prior = await this.prisma.storeOrder.findUnique({ where: { idempotencyKey: dto.idempotencyKey } });
      if (prior) {
        if (prior.buyerUserId !== user.id) throw Err.conflict('IDEMPOTENCY_KEY_REUSED');
        return prior;
      }
    }
    const store = await this.prisma.organization.findFirst({ where: { id: orgId, status: 'VERIFIED', type: { in: [...STORE_TYPES] } } });
    if (!store) throw Err.notFound();
    const phone = normalizeIraqiMobile(dto.phone);
    if (!phone) throw Err.bad('INVALID_PHONE');
    if (dto.fulfilment === 'DELIVERY' && !dto.address?.trim()) throw Err.bad('ADDRESS_REQUIRED');
    if (dto.buyerOrgId) {
      const m = await this.prisma.membership.count({ where: { userId: user.id, orgId: dto.buyerOrgId, active: true } });
      if (!m) throw Err.forbidden('NOT_MEMBER_OF_BUYER_ORG');
    }
    const ids = [...new Set(dto.items.map((i) => i.productId))];
    const products = await this.prisma.storeProduct.findMany({ where: { id: { in: ids }, orgId, active: true } });
    if (products.length !== ids.length) throw Err.bad('PRODUCT_UNAVAILABLE');
    const out = products.filter((p) => !p.inStock);
    if (out.length) throw Err.conflict('OUT_OF_STOCK', 'Some items are out of stock', { products: out.map((p) => p.name) });
    const byId = new Map(products.map((p) => [p.id, p]));
    const qty = new Map<string, number>();
    for (const i of dto.items) qty.set(i.productId, (qty.get(i.productId) ?? 0) + i.qty);
    const items = [...qty].map(([productId, q]) => ({ productId, name: byId.get(productId)!.name, priceIqd: byId.get(productId)!.priceIqd, qty: q }));
    const total = items.reduce((t, i) => t + i.priceIqd * i.qty, 0);
    const o = await this.prisma.storeOrder.create({
      data: {
        orderNumber: `ENK-S-${Date.now().toString(36).toUpperCase()}-${this.crypto.token(3).toUpperCase().replace(/[^A-Z0-9]/g, 'X').slice(0, 3)}`,
        orgId,
        buyerUserId: user.id,
        buyerOrgId: dto.buyerOrgId,
        items,
        totalIqd: total,
        fulfilment: dto.fulfilment,
        address: dto.address?.trim() || null,
        phone,
        note: dto.note?.trim() || null,
        idempotencyKey: dto.idempotencyKey,
      },
    });
    await this.notifications.notifyMany(await this.staffIds(orgId), 'STORE_ORDER_NEW', 'طلب جديد', `${items.length} صنف · ${total.toLocaleString('en')} د.ع · ${dto.fulfilment === 'DELIVERY' ? 'توصيل' : 'استلام من المحل'}`, { storeOrderId: o.id });
    await this.audit.record({ actorUserId: user.id, action: 'STORE_ORDER_PLACE', resourceType: 'store_order', resourceId: o.id, orgId });
    return o;
  }

  @Get('me/store-orders')
  async mine(@CurrentUser() user: AuthUser) {
    const orders = await this.prisma.storeOrder.findMany({ where: { buyerUserId: user.id }, orderBy: { createdAt: 'desc' }, take: 100 });
    const stores = await this.prisma.organization.findMany({ where: { id: { in: [...new Set(orders.map((o) => o.orgId))] } }, select: { id: true, nameAr: true, phone: true, whatsapp: true, type: true } });
    const m = new Map(stores.map((s) => [s.id, s]));
    return orders.map((o) => ({ ...o, store: m.get(o.orgId) }));
  }

  private async withBuyers<T extends { buyerUserId: string; buyerOrgId: string | null }>(orders: T[]) {
    const users = await this.prisma.user.findMany({ where: { id: { in: [...new Set(orders.map((o) => o.buyerUserId))] } }, select: { id: true, fullNameAr: true } });
    const orgs = await this.prisma.organization.findMany({ where: { id: { in: orders.map((o) => o.buyerOrgId).filter((x): x is string => !!x) } }, select: { id: true, nameAr: true } });
    const un = new Map(users.map((u) => [u.id, u.fullNameAr]));
    const on = new Map(orgs.map((o) => [o.id, o.nameAr]));
    return orders.map((o) => ({ ...o, buyerName: un.get(o.buyerUserId), buyerOrgName: o.buyerOrgId ? on.get(o.buyerOrgId) : null }));
  }

  private async isStaff(userId: string, orgId: string) {
    return (await this.prisma.membership.count({ where: { userId, orgId, active: true, role: { in: [...STAFF] } } })) > 0;
  }
  private async requireStaff(userId: string, orgId: string) {
    if (!(await this.isStaff(userId, orgId))) throw Err.forbidden('STORE_STAFF_REQUIRED');
  }
  private async staffIds(orgId: string) {
    return (await this.prisma.membership.findMany({ where: { orgId, active: true, role: { in: [...STAFF] } }, select: { userId: true } })).map((m) => m.userId);
  }
}
