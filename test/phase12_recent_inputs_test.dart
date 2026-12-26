import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.customStatement("""
INSERT INTO campanas (id,nombre,fecha_inicio) VALUES ('a','Principal','2026-06-01'),('b','Otra','2026-06-01');
INSERT INTO productos (id,nombre_canonico,unidad,categoria) VALUES ('uno','Uno','L','HERBICIDA'),('dos','Dos','L','HERBICIDA'),('nuevo','Nuevo','L','HERBICIDA');
INSERT INTO productores (id,nombre) VALUES ('p','Productor');
INSERT INTO campana_lotes (id,campana_id,productor_id,hectareas) VALUES ('la','a','p',200),('lb','b','p',200);
INSERT INTO proveedores (id,nombre) VALUES ('prov','Proveedor');
""");
  });
  tearDown(() => db.close());

  test('recent purchase price uses original amount, product, currency and campaign', () async {
    await db.customStatement("""
INSERT INTO notas_compra (id,campana_id,proveedor_id,nro_nota,fecha,moneda,total_declarado_bs) VALUES
 ('n1','a','prov','1','2026-06-05','BOB',3000), ('n2','a','prov','2','2026-06-10','BOB',3700),
 ('n3','a','prov','3','2026-06-12','USD',6890), ('n4','b','prov','4','2026-06-15','BOB',7500),
 ('n5','a','prov','5','2026-06-16','BOB',4000), ('n6','a','prov','6','2026-06-17','BOB',7700);
INSERT INTO nota_compra_items (id,nota_compra_id,producto_id,cantidad_comprada,cantidad_devuelta,precio_unit_orig,precio_unit_bs,moneda,estado_entrega) VALUES
 ('i1','n1','uno',10000,0,300000,300000,'BOB','RECIBIDO'), ('i2','n2','uno',10000,0,370000,370000,'BOB','RECIBIDO'),
 ('i3','n3','uno',10000,0,100000,689000,'USD','RECIBIDO'), ('i4','n4','uno',10000,0,750000,750000,'BOB','RECIBIDO'),
 ('i5','n5','dos',10000,0,400000,400000,'BOB','RECIBIDO'), ('i6','n6','uno',10000,10000,770000,770000,'BOB','DEVUELTO');
""");
    final repo = ComprasRepository(db);
    Future<int?> price(String campaign, String product, String currency) =>
        repo.latestPurchaseUnitPrice(
          campaignId: campaign,
          productId: product,
          currency: currency,
        );
    expect(await price('a', 'uno', 'BOB'), 370000);
    expect(await price('a', 'uno', 'USD'), 100000);
    expect(await price('b', 'uno', 'BOB'), 750000);
    expect(await price('a', 'dos', 'BOB'), 400000);
    expect(await price('a', 'nuevo', 'BOB'), isNull);
  });

  test(
    'recent dose is the latest active field dose within campaign and product',
    () async {
      await db.customStatement("""
INSERT INTO aplicaciones (id,campana_id,campana_lote_id,orden_etapa,nombre_etapa,hectareas_aplicadas,fecha_aplicacion) VALUES
 ('a1','a','la',1,'Campo',200,'2026-06-05'), ('a2','a','la',2,'Campo',200,'2026-06-08'),
 ('a3','a','la',3,'Fija',200,'2026-06-10'), ('a4','a','la',4,'Anulada',200,'2026-06-12'),
 ('a5','b','lb',1,'Otra',200,'2026-06-15'), ('a6','a','la',5,'Semilla',200,'2026-06-16'),
 ('a7','a','la',6,'Otro producto',200,'2026-06-17');
INSERT INTO aplicacion_items (id,aplicacion_id,producto_id,modo_calculo,dosis_ha,cantidad_aplicada,estado) VALUES
 ('i1','a1','uno','DOSIS_HA',1000000,20000,'ACTIVO'), ('i2','a2','uno','DOSIS_HA',1505000,30100,'ACTIVO'),
 ('i3','a3','uno','CANTIDAD_FIJA',9900000,20000,'ACTIVO'), ('i4','a4','uno','DOSIS_HA',9900000,20000,'ANULADO'),
 ('i5','a5','uno','DOSIS_HA',3000000,60000,'ACTIVO'), ('i6','a6','uno','DOSIS_HA',9900000,20000,'ACTIVO'),
 ('i7','a7','dos','DOSIS_HA',2000000,40000,'ACTIVO');
INSERT INTO siembra_tratamientos (id,campana_id,campana_lote_id,aplicacion_id,bolsas_semilla,peso_bolsa_kg)
 VALUES ('s','a','la','a6',2,120000);
""");
      final repo = AplicacionesRepository(db);
      Future<int?> dose(String campaign, String product) =>
          repo.latestFieldDose(campaignId: campaign, productId: product);
      expect(await dose('a', 'uno'), 1505000);
      expect(await dose('b', 'uno'), 3000000);
      expect(await dose('a', 'dos'), 2000000);
      expect(await dose('a', 'nuevo'), isNull);
    },
  );
}
