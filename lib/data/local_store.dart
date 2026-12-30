import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'auth_service.dart';
import 'dart:io';
import 'database_backup_service.dart';
import 'enterprise_identity_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../domain/workflow.dart';
import '../domain/financial_rules.dart';

part 'local_store/workshop.dart';
part 'local_store/inventory_purchases.dart';
part 'local_store/sales.dart';
part 'local_store/purchase_receiving.dart';
part 'local_store/finance_admin.dart';
part 'local_store/ecosystem.dart';

Future<void> _recordInventoryMovement(
  DatabaseExecutor db,
  int itemId,
  double quantity,
  String type,
  String reason,
  String createdAt, {
  bool publishToLectura = true,
  int? relatedOrderId,
}) async {
  final movementId = await db.insert('inventory_movements', {
    'item_id': itemId,
    'movement_type': type,
    'quantity': quantity.abs(),
    'reason': reason,
    'related_order_id': relatedOrderId,
    'created_at': createdAt,
  });
  if (!publishToLectura) return;
  await db.insert('sync_outbox', {
    'entity': 'inventory_movement',
    'entity_id': movementId,
    'operation': 'CREATE',
    'payload': jsonEncode({
      'item_id': itemId,
      'movement_type': type,
      'quantity': quantity.abs(),
      'reason': reason,
      'related_order_id': relatedOrderId,
      'created_at': createdAt,
    }),
    'created_at': createdAt,
  });
}



List<String> _sortedDeviceModels(String brand, List<String> models) {
  final unique = models.toSet().toList();
  if (brand == 'Apple') return unique;
  int samsungGroup(String model) {
    if (RegExp(r'Galaxy S\d+ Ultra', caseSensitive: false).hasMatch(model)) return 0;
    if (RegExp(r'Galaxy Note', caseSensitive: false).hasMatch(model)) return 1;
    if (RegExp(r'Galaxy S\d+', caseSensitive: false).hasMatch(model)) return 2;
    if (RegExp(r'Galaxy Z', caseSensitive: false).hasMatch(model)) return 3;
    if (RegExp(r'Galaxy A', caseSensitive: false).hasMatch(model)) return 4;
    if (RegExp(r'Galaxy M', caseSensitive: false).hasMatch(model)) return 5;
    if (RegExp(r'Galaxy F', caseSensitive: false).hasMatch(model)) return 6;
    if (RegExp(r'Galaxy J', caseSensitive: false).hasMatch(model)) return 7;
    return 8;
  }
  final tokens = RegExp(r'\d+|\D+');
  int naturalCompare(String left, String right) {
    final a = tokens.allMatches(left.toLowerCase()).map((m) => m.group(0)!).toList();
    final b = tokens.allMatches(right.toLowerCase()).map((m) => m.group(0)!).toList();
    for (var i = 0; i < a.length && i < b.length; i++) {
      final an = int.tryParse(a[i]);
      final bn = int.tryParse(b[i]);
      final result = an != null && bn != null ? bn.compareTo(an) : a[i].compareTo(b[i]);
      if (result != 0) return result;
    }
    return a.length.compareTo(b.length);
  }
  unique.sort((a, b) {
    if (brand == 'Samsung') {
      final group = samsungGroup(a).compareTo(samsungGroup(b));
      if (group != 0) return group;
    }
    return naturalCompare(a, b);
  });
  return unique;
}


Future<void> _createDeviceCatalogTable(DatabaseExecutor db) async {
  await db.execute('''CREATE TABLE IF NOT EXISTS device_catalog(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_type TEXT NOT NULL,
    brand TEXT NOT NULL,
    model TEXT NOT NULL,
    sort_order INTEGER NOT NULL DEFAULT 0,
    active INTEGER NOT NULL DEFAULT 1,
    UNIQUE(device_type, brand, model)
  )''');
  await db.execute('CREATE INDEX IF NOT EXISTS idx_device_catalog_lookup ON device_catalog(device_type, brand, active, sort_order)');
  const catalog = <String, List<String>>{
    'Teléfono|Apple': ['iPhone 17 Pro Max','iPhone 17 Pro','iPhone 17','iPhone Air','iPhone 16 Pro Max','iPhone 16 Pro','iPhone 16 Plus','iPhone 16','iPhone 16e','iPhone 15 Pro Max','iPhone 15 Pro','iPhone 15 Plus','iPhone 15','iPhone 14 Pro Max','iPhone 14 Pro','iPhone 14 Plus','iPhone 14','iPhone 13 Pro Max','iPhone 13 Pro','iPhone 13','iPhone 13 mini','iPhone 12 Pro Max','iPhone 12 Pro','iPhone 12','iPhone 12 mini','iPhone 11 Pro Max','iPhone 11 Pro','iPhone 11','iPhone XS Max','iPhone XS','iPhone XR','iPhone X','iPhone 8 Plus','iPhone 8','iPhone 7 Plus','iPhone 7','iPhone 6s Plus','iPhone 6s','iPhone SE (3.ª generación)','iPhone SE (2.ª generación)','iPhone SE (1.ª generación)''iPhone 6','iPhone 6 Plus','iPhone 5s','iPhone 5c','iPhone 5','iPhone 4s','iPhone 4','iPhone 3GS','iPhone 3G','iPhone (1.ª generación)' ],
    'Tablet|Apple': ['iPad Pro 13 pulgadas (M4)','iPad Pro 11 pulgadas (M4)','iPad Pro 12.9 pulgadas (6.ª generación)','iPad Pro 11 pulgadas (4.ª generación)','iPad Pro 12.9 pulgadas (5.ª generación)','iPad Pro 11 pulgadas (3.ª generación)','iPad Air 13 pulgadas (M3)','iPad Air 11 pulgadas (M3)','iPad Air (5.ª generación)','iPad Air (4.ª generación)','iPad (A16)','iPad (10.ª generación)','iPad (9.ª generación)','iPad mini (A17 Pro)','iPad mini (6.ª generación)','iPad mini (5.ª generación)'],
    'Computadora|Apple': ['MacBook Air 13 pulgadas (M4)','MacBook Air 15 pulgadas (M4)','MacBook Air 13 pulgadas (M3)','MacBook Air 15 pulgadas (M3)','MacBook Pro 14 pulgadas (M4)','MacBook Pro 16 pulgadas (M4 Pro/Max)','MacBook Pro 14 pulgadas (M3)','MacBook Pro 16 pulgadas (M3 Pro/Max)','iMac 24 pulgadas (M4)','iMac 24 pulgadas (M3)','Mac mini (M4)','Mac mini (M4 Pro)','Mac Studio (M4 Max)','Mac Studio (M3 Ultra)','Mac Pro (M2 Ultra)'],
    'Teléfono|Samsung': ['Galaxy S23 Ultra','Galaxy S23+','Galaxy S23','Galaxy S23 FE','Galaxy Z Fold5','Galaxy Z Flip5','Galaxy A05s','Galaxy A05','Galaxy A15 5G','Galaxy A15 4G','Galaxy A25 5G','Galaxy A24','Galaxy A34 5G','Galaxy A54 5G','Galaxy M34 5G','Galaxy M54 5G','Galaxy S24','Galaxy S24+','Galaxy S24 Ultra','Galaxy S24 FE','Galaxy S25','Galaxy S25+','Galaxy S25 Ultra','Galaxy S25 Edge','Galaxy S25 FE','Galaxy S26','Galaxy S26+','Galaxy S26 Ultra','Galaxy S26 FE','Galaxy Z Flip6','Galaxy Z Fold6','Galaxy Z Flip7','Galaxy Z Flip7 FE','Galaxy Z Fold7','Galaxy Z Flip8','Galaxy Z Fold8','Galaxy A06','Galaxy A16 4G','Galaxy A16 5G','Galaxy A17 4G','Galaxy A17 5G','Galaxy A26 5G','Galaxy A36 5G','Galaxy A56 5G','Galaxy A27 5G','Galaxy A37 5G','Galaxy A57 5G','Galaxy M15','Galaxy M16','Galaxy M35','Galaxy M36','Galaxy M55','Galaxy M56','Galaxy S22 Ultra','Galaxy S22+','Galaxy S22','Galaxy S21 FE 5G','Galaxy A04','Galaxy A04s','Galaxy A04e','Galaxy A14 5G','Galaxy A14 4G','Galaxy A24 4G','Galaxy A23 5G','Galaxy A23 4G','Galaxy A53 5G','Galaxy A73 5G','Galaxy M13','Galaxy M23 5G','Galaxy M33 5G','Galaxy M53 5G','Galaxy Z Fold4','Galaxy Z Flip4','Galaxy F13','Galaxy F23 5G','Galaxy F54 5G','Galaxy F34 5G','Galaxy S21 Ultra','Galaxy S21+','Galaxy S21','Galaxy S21 FE','Galaxy S20 FE','Galaxy A03','Galaxy A03s','Galaxy A03 Core','Galaxy A13 5G','Galaxy A13 4G','Galaxy A33 5G','Galaxy M12','Galaxy M22','Galaxy M32','Galaxy M52 5G','Galaxy M62','Galaxy Z Fold3','Galaxy Z Flip3','Galaxy Note20 Ultra','Galaxy Note20','Galaxy S10+','Galaxy S10','Galaxy S10e','Galaxy S10 5G','Galaxy Note10+','Galaxy Note10','Galaxy Note9','Galaxy Note8','Galaxy S9+','Galaxy S9','Galaxy S8+','Galaxy S8','Galaxy S7 edge','Galaxy S7','Galaxy S6 edge+','Galaxy S6 edge','Galaxy S6','Galaxy A90 5G','Galaxy A80','Galaxy A70','Galaxy A60','Galaxy A50','Galaxy A50s','Galaxy A40','Galaxy A30','Galaxy A30s','Galaxy A20','Galaxy A20s','Galaxy A10','Galaxy A10s','Galaxy A9 (2018)','Galaxy A8s','Galaxy A8 (2018)','Galaxy A7 (2018)','Galaxy A6+','Galaxy A6','Galaxy J8','Galaxy J7 Duo','Galaxy J7 Pro','Galaxy J6+','Galaxy J6','Galaxy J4+','Galaxy J4','Galaxy J3 (2018)','Galaxy J2 Core','Galaxy J2 Pro (2018)','Galaxy On6','Galaxy On8 (2018)','Galaxy C9 Pro','Galaxy C7 Pro','Galaxy C5 Pro''Galaxy S5','Galaxy S4','Galaxy S4 LTE-A','Galaxy S4 mini','Galaxy S4 Active','Galaxy S4 Zoom','Galaxy S3','Galaxy S3 mini','Galaxy S3 Neo','Galaxy S2','Galaxy S2 Plus','Galaxy S2 LTE','Galaxy S','Galaxy Note 4','Galaxy Note 3','Galaxy Note 3 Neo','Galaxy Note 2','Galaxy Note','Galaxy Mega 6.3','Galaxy Mega 5.8','Galaxy Grand 2','Galaxy Grand Neo','Galaxy Grand Prime','Galaxy Core Prime','Galaxy Core 2','Galaxy Core Advance','Galaxy Ace 4','Galaxy Ace 3','Galaxy Ace 2','Galaxy Trend Plus','Galaxy Fame','Galaxy Young 2','Galaxy Star 2','Galaxy Pocket 2','Galaxy A3 (2015)','Galaxy A5 (2015)','Galaxy A7 (2015)','Galaxy S II','Galaxy S II Plus','Galaxy S II LTE','Galaxy S III mini','Galaxy S III Neo','Galaxy S4 mini','Galaxy S4 Active','Galaxy S4 Zoom','Galaxy S5 mini','Galaxy S5 Active','Galaxy S5 Neo','Galaxy Note II','Galaxy Note 4','Galaxy Note Edge','Galaxy Grand','Galaxy Grand Neo','Galaxy Grand Prime','Galaxy Core','Galaxy Core Plus','Galaxy Ace 2','Galaxy Ace 3','Galaxy Ace 4','Galaxy Trend','Galaxy Fame','Galaxy Young','Galaxy Pocket','Galaxy Star','Galaxy S Advance','Galaxy S Duos','Galaxy R','Galaxy W','Galaxy Y','Galaxy Mini 2','Galaxy Gio','Galaxy Fit','Galaxy Spica','Galaxy i7500'],
    'Teléfono|Xiaomi': ['Xiaomi 13 Ultra','Xiaomi 13T Pro','Xiaomi 13T','Xiaomi 13 Pro','Xiaomi 13','Xiaomi 13 Lite','Xiaomi Civi 3','Xiaomi 14','Xiaomi 14 Ultra','Xiaomi 14T','Xiaomi 14T Pro','Xiaomi 15','Xiaomi 15 Pro','Xiaomi 15 Ultra','Xiaomi 15S Pro','Xiaomi 15T','Xiaomi 15T Pro','Xiaomi 17','Xiaomi 17 Pro','Xiaomi 17 Pro Max','Xiaomi 17 Ultra','Redmi Note 13','Redmi Note 13 Pro','Redmi Note 13 Pro+','Redmi Note 14','Redmi Note 14 5G','Redmi Note 14 Pro','Redmi Note 14 Pro 5G','Redmi Note 14 Pro+ 5G','Redmi Note 15','Redmi Note 15 Pro','Redmi Note 15 Pro+','Redmi 13','Redmi 14C','Redmi A3','Redmi A4','Redmi A5','Redmi 15C','Redmi K70','Redmi K80','Redmi K80 Pro','Redmi K90','Redmi K90 Pro','Xiaomi 12','Xiaomi 12 Pro','Xiaomi 12 Lite','Xiaomi 12T','Xiaomi 12T Pro','Xiaomi 12S','Xiaomi 12S Pro','Xiaomi 12S Ultra','Xiaomi 12 Pro Dimensity','Xiaomi Civi 2','Xiaomi Mix Fold 2','Xiaomi Mi 11','Xiaomi Mi 11 Ultra','Xiaomi Mi 11 Lite 5G','Xiaomi Mi 11T','Xiaomi 11T Pro','Xiaomi 11T','Xiaomi 11 Lite 5G NE','Xiaomi 11i HyperCharge','Xiaomi 11i','Xiaomi 12X','Xiaomi Civi','Xiaomi Mix 4','Xiaomi Mix Fold','Xiaomi Mi 8 Pro','Xiaomi Mi 8','Xiaomi Mi 8 Lite','Xiaomi Mi 8 SE','Xiaomi Mi 8 Explorer Edition','Xiaomi Mi 6','Xiaomi Mi 6X','Xiaomi Mi 5s Plus','Xiaomi Mi 5s','Xiaomi Mi 5','Xiaomi Mi A2','Xiaomi Mi A2 Lite','Xiaomi Mi A1','Xiaomi Mi Max 3','Xiaomi Mi Max 2','Xiaomi Mi Mix 3','Xiaomi Mi Mix 2S','Xiaomi Mi Mix 2','Xiaomi Mi Note 3','Xiaomi Mi Note 2','Xiaomi Mi Play','Xiaomi Mi 9','Xiaomi Mi 9 SE','Xiaomi Mi 9T','Xiaomi Mi 9T Pro','Xiaomi Mi CC9','Xiaomi Mi CC9e','Xiaomi Mi 9 Pro 5G''Xiaomi Mi 4','Xiaomi Mi 3','Xiaomi Mi 2S','Xiaomi Mi 2A','Xiaomi Mi 2','Xiaomi Mi 1S','Xiaomi Mi 1','Xiaomi Redmi 1S','Xiaomi Redmi 1','Xiaomi Redmi Note 4G','Xiaomi Redmi Note'],
    'Teléfono|Redmi': ['Redmi Note 12 Pro+ 5G','Redmi Note 12 Pro 5G','Redmi Note 12 5G','Redmi Note 12 4G','Redmi Note 12S','Redmi Note 12R','Redmi 12 5G','Redmi 12','Redmi 13C','Redmi A2+','Redmi A2','Redmi 13','Redmi 14C','Redmi A3','Redmi A4','Redmi A5','Redmi 15C','Redmi Note 13','Redmi Note 13 Pro','Redmi Note 13 Pro+','Redmi Note 14','Redmi Note 14 5G','Redmi Note 14 Pro','Redmi Note 14 Pro 5G','Redmi Note 14 Pro+ 5G','Redmi Note 15','Redmi Note 15 Pro','Redmi Note 15 Pro+','Redmi K70','Redmi K80','Redmi K80 Pro','Redmi K90','Redmi K90 Pro','Redmi Note 11','Redmi Note 11S','Redmi Note 11 Pro','Redmi Note 11 Pro 5G','Redmi Note 11 Pro+ 5G','Redmi Note 11T 5G','Redmi Note 11T Pro','Redmi Note 11T Pro+','Redmi Note 12 Pro Speed Edition','Redmi Note 12 Turbo','Redmi K50','Redmi K50 Pro','Redmi K50 Gaming','Redmi K60','Redmi K60E','Redmi K60 Pro','Redmi 10 2022','Redmi 10C','Redmi 10A','Redmi 11 Prime','Redmi 11 Prime 5G','Redmi A1','Redmi A1+','Redmi Note 10 Pro','Redmi Note 10S','Redmi Note 10 5G','Redmi Note 10','Redmi Note 10T 5G','Redmi Note 10 Lite','Redmi 10','Redmi 10 Prime','Redmi 9A Sport','Redmi 9i Sport','Redmi K40','Redmi K40 Pro','Redmi K40 Gaming','Redmi Note 8 Pro','Redmi Note 8','Redmi Note 8T','Redmi Note 7 Pro','Redmi Note 7','Redmi Note 6 Pro','Redmi Note 5 Pro','Redmi Note 5','Redmi 8','Redmi 8A','Redmi 7','Redmi 7A','Redmi 6 Pro','Redmi 6','Redmi 6A','Redmi 5 Plus','Redmi 5','Redmi 5A','Redmi 4X','Redmi 4A','Redmi 4 Prime','Redmi S2','Redmi Y2','Redmi Y3','Redmi Go''Redmi 1S','Redmi 1','Redmi Note 4G','Redmi Note'],
    'Teléfono|POCO': ['POCO F5 Pro','POCO F5','POCO X5 Pro 5G','POCO X5 5G','POCO M5s','POCO M5','POCO C65','POCO C55','POCO C75','POCO C71','POCO C85','POCO F6','POCO F6 Pro','POCO F7','POCO F7 Pro','POCO F7 Ultra','POCO F8 Pro','POCO F8 Ultra','POCO M6','POCO M6 Pro','POCO M7','POCO M7 Pro 5G','POCO M7 Plus','POCO X6','POCO X6 Pro','POCO X7','POCO X7 Pro','POCO X8 Pro','POCO X8 Pro Max','POCO F4','POCO F4 GT','POCO X4 Pro 5G','POCO X4 GT','POCO M4 5G','POCO M4 Pro 5G','POCO M4 Pro 4G','POCO C40','POCO C50','POCO X5','POCO X5 Pro','POCO F3','POCO F3 GT','POCO X3 GT','POCO X3 Pro','POCO M3 Pro 5G','POCO F1'],
    'Teléfono|Motorola': ['Motorola Edge 40 Pro','Motorola Edge 40 Neo','Motorola Edge 40','Motorola Edge+ (2023)','Moto G84 5G','Moto G54 5G','Moto G34 5G','Moto G24 Power','Moto G24','Moto G23','Moto G14','Moto G13','Moto E13','Moto E22s','Moto G04','Moto G04s','Moto G05','Moto G15','Moto G15 Power','Moto G35 5G','Moto G55 5G','Moto G75 5G','Moto G85 5G','Moto G Power 2025','Moto G 2025','Moto G56 5G','Moto G86 5G','Moto G96 5G','Moto G57','Moto G57 Power','Moto Edge 50 Fusion','Motorola Edge 50 Pro','Motorola Edge 50 Ultra','Motorola Edge 60','Motorola Edge 60 Fusion','Motorola Edge 60 Pro','Motorola Edge 60 Neo','Motorola Edge 70','Motorola Signature','Razr 50','Razr 50 Ultra','Razr 60','Razr 60 Ultra','Razr 70','Motorola Edge 30 Ultra','Motorola Edge 30 Fusion','Motorola Edge 30 Neo','Motorola Edge 30','Motorola Edge (2022)','Motorola Edge+ (2022)','Motorola Razr 2022','Moto G Stylus 5G (2022)','Moto G Stylus (2022)','Moto G Power (2022)','Moto G 5G (2022)','Moto G82 5G','Moto G72','Moto G62 5G','Moto G52','Moto G42','Moto G32','Moto G22','Moto E32','Moto E22','Moto E22i','Motorola Edge 20 Pro','Motorola Edge 20','Motorola Edge 20 Lite','Motorola Edge 30 Pro','Motorola Edge (2021)','Motorola Edge+ (2021)','Motorola Razr 5G (2020)','Moto G100','Moto G200 5G','Moto G71 5G','Moto G60s','Moto G60','Moto G51 5G','Moto G50 5G','Moto G40 Fusion','Moto G31','Moto G30','Moto G Power (2021)','Moto G Stylus (2021)','Moto G Play (2021)','Moto E20','Moto E40','Moto E30','Motorola One Vision','Motorola One Action','Motorola One Zoom','Motorola One Macro','Motorola One','Motorola One Power','Motorola One Hyper','Motorola Moto Z3','Motorola Moto Z3 Play','Motorola Moto Z2 Force','Motorola Moto Z2 Play','Motorola Moto Z','Motorola Moto Z Play','Moto G7 Plus','Moto G7','Moto G7 Power','Moto G7 Play','Moto G6 Plus','Moto G6','Moto G6 Play','Moto G5S Plus','Moto G5S','Moto G5 Plus','Moto G5','Moto G4 Plus','Moto G4','Moto E6 Plus','Moto E6','Moto E5 Plus','Moto E5 Play','Moto E5','Moto E4 Plus','Moto E4','Moto C Plus','Moto C''Moto X (2.ª generación)','Moto X (1.ª generación)','Moto G (2.ª generación)','Moto G (1.ª generación)','Moto E (1.ª generación)','Moto Maxx','Droid Turbo','Droid Mini','Droid Ultra','Droid Razr M','Droid Razr HD','Droid Razr Maxx HD','Moto Razr HD','Moto Defy Mini','Moto Defy+','Motorola Droid X','Motorola Droid X2','Motorola Droid 3','Motorola Droid 4','Motorola Droid Bionic','Motorola Droid Razr','Motorola Droid Razr Maxx','Motorola Atrix 4G','Motorola Atrix 2','Motorola Photon 4G','Motorola Milestone 2','Motorola Milestone 3','Motorola Defy','Motorola Backflip','Motorola Charm','Motorola Cliq','Motorola Cliq 2','Motorola Flipout','Motorola Bravo','Motorola Xoom'],
    'Teléfono|HONOR': ['HONOR Magic5 Pro','HONOR Magic5','HONOR Magic5 Lite','HONOR 90','HONOR 90 Lite','HONOR X9b','HONOR X8b','HONOR X7b','HONOR X6a','HONOR X5 Plus','HONOR Play 8T','HONOR Magic6 Lite','HONOR Magic6 Pro','HONOR Magic7','HONOR Magic7 Pro','HONOR Magic7 RSR Porsche Design','HONOR Magic8','HONOR Magic8 Pro','HONOR Magic8 Lite','HONOR Magic9','HONOR 200','HONOR 200 Pro','HONOR 300','HONOR 300 Pro','HONOR 300 Ultra','HONOR 400','HONOR 400 Pro','HONOR 500','HONOR X5b','HONOR X6b','HONOR X7c','HONOR X8c','HONOR X9c','HONOR X9c Smart','HONOR X8d','HONOR X7d','HONOR X6d','HONOR 600','HONOR 600 Pro','HONOR Magic4 Pro','HONOR Magic4','HONOR Magic4 Lite','HONOR Magic V','HONOR 70 Pro+','HONOR 70 Pro','HONOR 70','HONOR 60 SE','HONOR X40 GT','HONOR X40','HONOR X30','HONOR X8','HONOR X7','HONOR X6','HONOR Play 6T Pro','HONOR Play 6T','HONOR 50','HONOR 50 Lite','HONOR 50 SE','HONOR 60','HONOR 60 Pro','HONOR Magic3','HONOR Magic3 Pro','HONOR Magic3 Pro+','HONOR X30 Max','HONOR X30i','HONOR X20','HONOR X20 SE','HONOR X9','HONOR Play 5T Pro','HONOR Play 20','HONOR View20','HONOR View10','HONOR 10','HONOR 10 Lite','HONOR 9','HONOR 9 Lite','HONOR 8X','HONOR 8C','HONOR 8A','HONOR 8 Pro','HONOR 7X','HONOR 7A','HONOR 7C','HONOR 6X','HONOR Play','HONOR Note10''HONOR 6','HONOR 6 Plus','HONOR 4X','HONOR 3C','HONOR 3X','HONOR 3'],
    'Teléfono|Huawei': ['Huawei P60 Pro','Huawei P60','Huawei P60 Art','Huawei Mate X3','Huawei Mate 60 Pro','Huawei Mate 60 Pro+','Huawei Mate 60','Huawei nova 11 Pro','Huawei nova 11','Huawei nova 11i','Huawei nova Y91','Huawei Pura 70','Huawei Pura 70 Pro','Huawei Pura 70 Ultra','Huawei Pura 80','Huawei Pura 80 Pro','Huawei Pura 80 Ultra','Huawei Pura 90','Huawei Pura 90 Pro','Huawei Mate 70','Huawei Mate 70 Pro','Huawei Mate 70 Pro+','Huawei Mate 70 RS Ultimate','Huawei Mate 80','Huawei Mate 80 Pro','Huawei Mate X6','Huawei Mate X7','Huawei nova 13','Huawei nova 13 Pro','Huawei nova 14','Huawei nova 14 Pro','Huawei nova 14i','Huawei Mate 50 Pro','Huawei Mate 50','Huawei Mate 50E','Huawei Mate 50 RS Porsche Design','Huawei nova 10 Pro','Huawei nova 10','Huawei nova 10 SE','Huawei nova 10z','Huawei P50 Pocket','Huawei P50E','Huawei Mate Xs 2','Huawei Enjoy 50 Pro','Huawei P50 Pro','Huawei P50','Huawei Mate 40 Pro','Huawei Mate 40E','Huawei nova 9 Pro','Huawei nova 9','Huawei nova 8i','Huawei nova 8','Huawei nova 8 Pro','Huawei nova Y60','Huawei nova Y70','Huawei Enjoy 20e','Huawei Enjoy 20 SE','Huawei Mate X2','Huawei Mate 40 RS Porsche Design','Huawei P30 Pro','Huawei P30','Huawei P30 Lite','Huawei P20 Pro','Huawei P20','Huawei P20 Lite','Huawei P10 Plus','Huawei P10','Huawei P10 Lite','Huawei Mate 20 Pro','Huawei Mate 20','Huawei Mate 20 Lite','Huawei Mate 10 Pro','Huawei Mate 10','Huawei Mate 9','Huawei Mate 9 Pro','Huawei nova 5T','Huawei nova 4','Huawei nova 3','Huawei nova 3i','Huawei nova 2i','Huawei nova 2','Huawei Y9 (2019)','Huawei Y7 (2019)','Huawei Y6 (2019)','Huawei Y5 (2019)','Huawei Y9 (2018)','Huawei Y7 Pro (2018)','Huawei Y6 (2018)','Huawei Y5 Prime (2018)','Huawei P Smart (2019)','Huawei P Smart (2018)','Huawei Enjoy 9 Plus','Huawei Enjoy 8 Plus','Huawei Enjoy 7S''Huawei P7','Huawei P6','Huawei P2','Huawei P1','Huawei Mate 7','Huawei Ascend Mate 2','Huawei Ascend Mate','Huawei Ascend G7','Huawei Ascend G6','Huawei Ascend G630','Huawei Ascend G610','Huawei Ascend Y550','Huawei Ascend Y530','Huawei Ascend Y330','Huawei Ascend Y300','Huawei Ascend Y200','Huawei Honor 6','Huawei Honor 6 Plus','Huawei Honor 4X','Huawei Honor 3C','Huawei Honor 3X','Huawei Honor 3'],
    'Teléfono|OPPO': ['OPPO Find X6 Pro','OPPO Find X6','OPPO Find N3 Flip','OPPO Find N3','OPPO Reno10 Pro+','OPPO Reno10 Pro','OPPO Reno10','OPPO Reno8 T 5G','OPPO Reno8 T 4G','OPPO A98 5G','OPPO A78 5G','OPPO A78 4G','OPPO A58 5G','OPPO A58 4G','OPPO A38','OPPO A18','OPPO A17k','OPPO Find X8','OPPO Find X8 Pro','OPPO Find X8 Ultra','OPPO Find X9','OPPO Find X9 Pro','OPPO Find X9 Ultra','OPPO Find X10','OPPO Find X10 Pro Max','OPPO Reno12','OPPO Reno12 Pro','OPPO Reno13','OPPO Reno13 Pro','OPPO Reno14','OPPO Reno14 Pro','OPPO Reno15','OPPO Reno15 Pro','OPPO A3','OPPO A5 Pro','OPPO A5x','OPPO A6 Pro','OPPO A6x','OPPO K12 Plus','OPPO Find X5 Pro','OPPO Find X5','OPPO Find X5 Lite','OPPO Find N2','OPPO Find N2 Flip','OPPO Reno8 Pro+ 5G','OPPO Reno8 Pro 5G','OPPO Reno8 5G','OPPO Reno8 4G','OPPO Reno7 4G','OPPO Reno7 Z 5G','OPPO A96','OPPO A77s','OPPO A77 5G','OPPO A57','OPPO A57s','OPPO A17','OPPO A1 Pro','OPPO K10','OPPO K10 5G','OPPO K10 Pro','OPPO Find X3 Pro','OPPO Find X3 Neo','OPPO Find X3 Lite','OPPO Find X3','OPPO Find N','OPPO Reno6 Pro 5G','OPPO Reno6 5G','OPPO Reno6 Z','OPPO Reno5 5G','OPPO Reno5 Pro 5G','OPPO A95','OPPO A94 5G','OPPO A74 5G','OPPO A74','OPPO A54 5G','OPPO A54','OPPO A16','OPPO A16s','OPPO A15s','OPPO K9 Pro','OPPO Reno 10x Zoom','OPPO Reno 2','OPPO Reno 2Z','OPPO Reno 2F','OPPO Reno Z','OPPO Reno','OPPO R17 Pro','OPPO R17','OPPO R15 Pro','OPPO R15','OPPO R11s','OPPO R11','OPPO F11 Pro','OPPO F11','OPPO F9','OPPO F7','OPPO F5','OPPO A9 (2020)','OPPO A5 (2020)','OPPO A7','OPPO A5s','OPPO A3s','OPPO A1k','OPPO A83','OPPO A57 (2016)','OPPO A37''OPPO Find 7','OPPO Find 7a','OPPO Find 5','OPPO N3','OPPO N1','OPPO R5','OPPO R3','OPPO R1','OPPO Neo 3','OPPO Joy 3','OPPO Joy'],
    'Teléfono|vivo': ['vivo X100 Pro','vivo X100','vivo X90 Pro+','vivo X90 Pro','vivo X90','vivo V29 Pro','vivo V29','vivo V29 Lite','vivo V27 Pro','vivo V27','vivo Y100','vivo Y36','vivo Y27','vivo Y17s','vivo Y02T','vivo T2 Pro','vivo T2x','vivo X200','vivo X200 Pro','vivo X200 Pro mini','vivo X200 Ultra','vivo X300','vivo X300 Pro','vivo X300 Ultra','vivo V40','vivo V40 Lite','vivo V40e','vivo V50','vivo V50 Lite','vivo V60','vivo V60 Lite','vivo V70','vivo Y19s','vivo Y29','vivo Y300','vivo Y300 Plus','vivo Y400','vivo Y500','vivo X80 Pro','vivo X80','vivo X80 Lite','vivo X Fold','vivo X Note','vivo V25 Pro','vivo V25','vivo V25e','vivo V23e 5G','vivo V23','vivo V23 Pro','vivo T1 5G','vivo T1 Pro','vivo T1x','vivo Y22s','vivo Y22','vivo Y16','vivo Y35','vivo Y02','vivo Y75 5G','vivo Y55 5G','vivo Y21T','vivo S15','vivo S15 Pro','vivo S15e','vivo S16','vivo S16 Pro','vivo S16e','vivo X70 Pro+','vivo X70 Pro','vivo X70','vivo X60 Pro+','vivo X60 Pro','vivo X60','vivo V21 5G','vivo V21e','vivo V20','vivo V20 SE','vivo Y76 5G','vivo Y72 5G','vivo Y53s','vivo Y33s','vivo Y21','vivo Y20s','vivo Y15s','vivo Y1s','vivo S10 Pro','vivo S10','vivo X27 Pro','vivo X27','vivo X23','vivo X21','vivo X21i','vivo X20 Plus','vivo X20','vivo V15 Pro','vivo V15','vivo V11 Pro','vivo V11','vivo V9','vivo V7+','vivo V7','vivo Y95','vivo Y93','vivo Y91','vivo Y81','vivo Y71','vivo Y69','vivo Y66','vivo Y55s','vivo Y53','vivo Y21L','vivo Z1 Pro','vivo Z1','vivo Z3','vivo Z3i''vivo Xplay 3S','vivo Xshot','vivo X3','vivo X5Max','vivo X5','vivo X1','vivo Y28','vivo Y15','vivo Y11'],
    'Teléfono|iQOO': ['iQOO 13','iQOO 15','iQOO Neo10','iQOO Neo10 Pro','iQOO Neo10R','iQOO Neo11','iQOO Z9 Turbo+','iQOO Z10','iQOO Z10 Turbo','iQOO Z10 Turbo Pro','iQOO Z11','iQOO 9','iQOO 9 Pro','iQOO 9 SE','iQOO 9T','iQOO 10','iQOO 10 Pro','iQOO 11','iQOO 11 Pro','iQOO Neo 6','iQOO Neo 6 SE','iQOO Neo 7','iQOO Neo 7 SE','iQOO Z6','iQOO Z6 Pro','iQOO Z6x','iQOO Z6 Lite','iQOO Z6 44W','iQOO Z5x','iQOO 7','iQOO 7 Legend','iQOO 8','iQOO 8 Pro','iQOO Neo 5','iQOO Neo 5 Lite','iQOO Neo 5S','iQOO Z3','iQOO Z5'],
    'Teléfono|realme': ['realme 11 Pro+','realme 11 Pro','realme 11 5G','realme 11x 5G','realme C55','realme C53','realme C51','realme Narzo 60 Pro','realme Narzo 60','realme Narzo N55','realme GT3','realme 12','realme 12 Pro','realme 12 Pro+','realme 13','realme 13 Pro','realme 13 Pro+','realme 14','realme 14 Pro','realme 14 Pro+','realme 14x','realme 15','realme 15 Pro','realme 15T','realme 16','realme 16 Pro','realme 16 Pro+','realme GT 6','realme GT 7','realme GT 7T','realme GT 8 Pro','realme C65','realme C75','realme C85','realme Note 60','realme Neo7','realme GT 2 Pro','realme GT 2','realme GT Neo 3','realme 10 Pro+','realme 10 Pro','realme 10 5G','realme 10','realme 9 Pro+','realme 9 Pro','realme 9i 5G','realme 9i','realme 9 5G','realme C35','realme C33','realme C30','realme C31','realme C25Y','realme Narzo 50','realme Narzo 50A Prime','realme Narzo 50i Prime','realme Narzo 50 Pro 5G','realme GT Master Edition','realme GT Neo 2','realme GT Neo 2T','realme GT Neo Flash','realme 8 Pro','realme 8 5G','realme 8','realme 8i','realme 8s 5G','realme 7 Pro','realme 7 5G','realme 7i','realme C25s','realme C21Y','realme C21','realme C20','realme Narzo 30 Pro 5G','realme Narzo 30 5G','realme Narzo 30A','realme Narzo 50A','realme X2 Pro','realme X2','realme XT','realme X','realme 5 Pro','realme 5','realme 5i','realme 3 Pro','realme 3','realme 3i','realme 2 Pro','realme 2','realme C2','realme 1'],
    'Teléfono|OnePlus': ['OnePlus Open','OnePlus 11','OnePlus 11R','OnePlus Ace 2 Pro','OnePlus Ace 2V','OnePlus Ace 2','OnePlus Nord 3 5G','OnePlus Nord CE 3 5G','OnePlus Nord CE 3 Lite 5G','OnePlus Nord N30 5G','OnePlus 12','OnePlus 12R','OnePlus 13','OnePlus 13R','OnePlus 13s','OnePlus 13T','OnePlus 15','OnePlus 15R','OnePlus Nord 4','OnePlus Nord 5','OnePlus Nord CE4','OnePlus Nord CE5','OnePlus Ace 5','OnePlus Ace 5 Pro','OnePlus Ace 6','OnePlus 10 Pro','OnePlus 10T','OnePlus 10R','OnePlus Ace','OnePlus Ace Pro','OnePlus Ace Racing Edition','OnePlus Nord 2T','OnePlus Nord CE 2 5G','OnePlus Nord CE 2 Lite 5G','OnePlus Nord N20 5G','OnePlus Nord N20 SE','OnePlus Nord N300 5G','OnePlus 9 Pro','OnePlus 9','OnePlus 9R','OnePlus 8T','OnePlus Nord 2 5G','OnePlus Nord CE 5G','OnePlus Nord N200 5G','OnePlus Nord N10 5G','OnePlus Nord N100','OnePlus 7 Pro','OnePlus 7','OnePlus 7T Pro','OnePlus 7T','OnePlus 6T','OnePlus 6','OnePlus 5T','OnePlus 5','OnePlus 3T','OnePlus 3'],
    'Teléfono|Google': ['Pixel 8 Pro','Pixel 8','Pixel 7a','Pixel Fold','Pixel 8a','Pixel 9','Pixel 9 Pro','Pixel 9 Pro XL','Pixel 9 Pro Fold','Pixel 9a','Pixel 10','Pixel 10 Pro','Pixel 10 Pro XL','Pixel 10 Pro Fold','Pixel 10a','Pixel 11','Pixel 11 Pro','Pixel 11 Pro XL','Pixel 7 Pro','Pixel 7','Pixel 6a','Pixel 6 Pro','Pixel 6','Pixel 5a 5G','Pixel 5','Pixel 4a 5G','Pixel 4a','Pixel 4 XL','Pixel 4','Pixel 3a XL','Pixel 3a','Pixel 3 XL','Pixel 3','Pixel 2 XL','Pixel 2','Pixel XL','Pixel'],
    'Teléfono|Nothing': ['Nothing Phone (2)','Nothing Phone (2a)','Nothing Phone (2a) Plus','Nothing Phone (3a)','Nothing Phone (3a) Pro','Nothing Phone (3)','Nothing Phone (4a)','Nothing Phone (4a) Pro','Nothing Phone (1)'],
    'Teléfono|TECNO': ['TECNO Phantom V Fold','TECNO Phantom V Flip','TECNO Camon 20 Premier 5G','TECNO Camon 20 Pro 5G','TECNO Camon 20 Pro','TECNO Camon 20','TECNO Pova 5 Pro 5G','TECNO Pova 5','TECNO Spark 10 Pro','TECNO Spark 10','TECNO Pop 7 Pro','TECNO Pop 7','TECNO Camon 30','TECNO Camon 30 Pro','TECNO Camon 30S','TECNO Camon 40','TECNO Camon 40 Pro','TECNO Camon 40 Premier','TECNO Pova 6','TECNO Pova 7','TECNO Pova 7 Pro','TECNO Pova 7 Ultra','TECNO Spark 30','TECNO Spark 30 Pro','TECNO Spark 40','TECNO Spark 40 Pro','TECNO Spark 40 Pro+','TECNO Pop 9','TECNO Pop 10','TECNO Phantom X2 Pro','TECNO Phantom X2','TECNO Camon 19 Pro 5G','TECNO Camon 19 Pro','TECNO Camon 19 Neo','TECNO Camon 19','TECNO Pova 4 Pro','TECNO Pova 4','TECNO Pova 3','TECNO Pova Neo 2','TECNO Pova Neo 5G','TECNO Spark 9 Pro','TECNO Spark 9T','TECNO Spark 9','TECNO Spark 8 Pro','TECNO Pop 6 Pro','TECNO Pop 6','TECNO Pop 6 Go','TECNO Pop 5 Pro','TECNO Phantom X','TECNO Camon 18 Premier','TECNO Camon 18P','TECNO Camon 18','TECNO Camon 17 Pro','TECNO Camon 17','TECNO Pova 2','TECNO Pova Neo','TECNO Spark 8','TECNO Spark 7 Pro','TECNO Spark 7','TECNO Pop 5','TECNO Pop 5 LTE','TECNO Phantom 9','TECNO Phantom 8','TECNO Camon 15 Premier','TECNO Camon 15 Pro','TECNO Camon 15','TECNO Camon 12 Pro','TECNO Camon 12','TECNO Camon 11 Pro','TECNO Camon 11','TECNO Spark 4','TECNO Spark 3 Pro','TECNO Spark 3','TECNO Pouvoir 3 Plus','TECNO Pouvoir 3','TECNO Pop 2 Plus'],
    'Teléfono|Infinix': ['Infinix Zero 30 5G','Infinix Zero 30 4G','Infinix GT 10 Pro','Infinix Note 30 VIP','Infinix Note 30 Pro','Infinix Note 30','Infinix Hot 30i','Infinix Hot 30','Infinix Hot 30 Play','Infinix Smart 8','Infinix Hot 40','Infinix Hot 50','Infinix Hot 50 Pro','Infinix Hot 50 Pro+','Infinix Hot 60','Infinix Hot 60 Pro','Infinix Hot 60 Pro+','Infinix Note 40','Infinix Note 40 Pro','Infinix Note 50','Infinix Note 50 Pro','Infinix Note 50 Pro+','Infinix GT 20 Pro','Infinix GT 30','Infinix GT 30 Pro','Infinix Smart 9','Infinix Smart 10','Infinix Zero Flip','Infinix Zero Ultra','Infinix Zero 20','Infinix Zero 5G 2023','Infinix Zero 5G','Infinix Note 12 VIP','Infinix Note 12 Pro 5G','Infinix Note 12 Pro','Infinix Note 12','Infinix Note 12 G96','Infinix Hot 20S','Infinix Hot 20 5G','Infinix Hot 20','Infinix Hot 20i','Infinix Hot 12','Infinix Hot 12 Play','Infinix Smart 6 HD','Infinix Smart 6 Plus','Infinix Smart 6','Infinix Zero X Pro','Infinix Zero X','Infinix Zero X Neo','Infinix Note 11 Pro','Infinix Note 11S','Infinix Note 11','Infinix Hot 11S','Infinix Hot 11','Infinix Hot 10T','Infinix Hot 10 Play','Infinix Smart 5','Infinix Note 10 Pro','Infinix Note 10','Infinix Hot 10','Infinix Zero 6 Pro','Infinix Zero 6','Infinix Zero 5 Pro','Infinix Zero 5','Infinix Note 6','Infinix Note 5 Stylus','Infinix Note 5','Infinix Note 4 Pro','Infinix Note 4','Infinix Hot 8','Infinix Hot 7 Pro','Infinix Hot 7','Infinix Hot 6X','Infinix Hot 6 Pro','Infinix Hot 6','Infinix Smart 3 Plus','Infinix Smart 2 HD','Infinix Smart 2','Infinix S4','Infinix S3X','Infinix S3''Infinix Zero'],
    'Teléfono|ZTE': ['nubia Z60 Ultra','nubia Z50S Pro','nubia Z50 Ultra','nubia RedMagic 9 Pro','nubia RedMagic 8S Pro','nubia RedMagic 8S Pro+','nubia Neo','ZTE Blade V50 Design','ZTE Blade A54','ZTE Blade A73','ZTE Blade A35','ZTE Blade A36','ZTE Blade A56','ZTE Blade V70','ZTE Blade V70 Max','ZTE Blade V80 Pro','nubia Z70 Ultra','nubia Z70S Ultra','nubia Z80 Ultra','nubia Neo 3','nubia Neo 3 GT','nubia Focus 2','nubia Focus 2 Ultra','nubia Air','nubia Flip 2','nubia RedMagic 10 Pro','nubia RedMagic 10 Pro+','nubia RedMagic 10S Pro','nubia RedMagic 11 Pro','nubia RedMagic 11 Pro+','nubia Z50','nubia Z40 Pro','nubia Z40S Pro','nubia RedMagic 8 Pro','nubia RedMagic 8 Pro+','nubia RedMagic 7S Pro','nubia RedMagic 7S','nubia Z30 Pro','ZTE Axon 40 Ultra','ZTE Axon 40 Pro','ZTE Blade V40 Vita','ZTE Blade V40 Pro','ZTE Blade A72','ZTE Blade A52','ZTE Blade A72s','ZTE Blade V40','nubia RedMagic 7 Pro','nubia RedMagic 7','nubia Z20','ZTE Axon 30 Ultra','ZTE Axon 30 5G','ZTE Axon 30 Pro','ZTE Blade V30','ZTE Blade V30 Vita','ZTE Blade A71','ZTE Blade A51','ZTE Blade A31','nubia RedMagic 3S','nubia RedMagic 3','nubia RedMagic Mars','nubia X','nubia Z18','nubia Z17S','nubia Z17','nubia Z11','ZTE Axon 10 Pro','ZTE Axon 9 Pro','ZTE Axon 7','ZTE Blade V10','ZTE Blade V9','ZTE Blade A7','ZTE Blade A6','ZTE Blade A5 (2019)''ZTE Nubia Z7','ZTE Nubia Z7 Max','ZTE Nubia Z7 mini','ZTE Nubia Z5S','ZTE Nubia Z5S mini','ZTE Nubia Z5','ZTE Grand S II','ZTE Grand S','ZTE Grand Memo II','ZTE Blade V','ZTE Blade L2','ZTE Blade Q Maxi','ZTE Blade Q','ZTE Open C','ZTE Open II'],
    'Teléfono|Nokia': ['Nokia G42 5G','Nokia C32','Nokia C22','Nokia G22','Nokia C12 Pro','Nokia C12','Nokia XR21','Nokia G42','Nokia G60','Nokia G400','HMD Pulse','HMD Pulse+','HMD Pulse Pro','HMD Skyline','HMD Fusion','HMD Crest','HMD Crest Max','Nokia G21','Nokia G11','Nokia G11 Plus','Nokia G60 5G','Nokia G50','Nokia X30 5G','Nokia X21 5G','Nokia C21','Nokia C21 Plus','Nokia C2 2nd Edition','Nokia X20','Nokia X10','Nokia G20','Nokia G10','Nokia C30','Nokia C20 Plus','Nokia C20','Nokia C10','Nokia XR20','Nokia 8.3 5G','Nokia 5.4','Nokia 3.4','Nokia 9 PureView','Nokia 8.1','Nokia 8 Sirocco','Nokia 8','Nokia 7.2','Nokia 7.1','Nokia 7 Plus','Nokia 6.1 Plus','Nokia 6.1','Nokia 6','Nokia 5.1 Plus','Nokia 5.1','Nokia 5','Nokia 4.2','Nokia 3.2','Nokia 3.1 Plus','Nokia 3.1','Nokia 2.2','Nokia 2.1','Nokia 1 Plus','Nokia 1''Nokia Lumia 930','Nokia Lumia 830','Nokia Lumia 730','Nokia Lumia 735','Nokia Lumia 630','Nokia Lumia 635','Nokia Lumia 530','Nokia Lumia 520','Nokia Lumia 1020','Nokia Lumia 1520','Nokia Lumia 1320','Nokia Lumia 925','Nokia Lumia 920','Nokia Lumia 820','Nokia Lumia 720','Nokia Lumia 620','Nokia Lumia 625','Nokia Lumia 510','Nokia X','Nokia X+','Nokia XL','Nokia Asha 503','Nokia Asha 502','Nokia Asha 500','Nokia Asha 501','Nokia Asha 230','Nokia Asha 210','Nokia Asha 205','Nokia Asha 200','Nokia 808 PureView','Nokia N9','Nokia E7','Nokia C7','Nokia C6-01','Nokia X7','Nokia N8','Nokia N9','Nokia N97','Nokia N97 mini','Nokia N86 8MP','Nokia N85','Nokia N82','Nokia N79','Nokia N78','Nokia N95','Nokia N96','Nokia E72','Nokia E71','Nokia E75','Nokia E66','Nokia E52','Nokia E5','Nokia C5','Nokia X6','Nokia X3','Nokia 701','Nokia 700','Nokia 603','Nokia 500','Nokia 5530 XpressMusic','Nokia 5800 XpressMusic','Nokia 5230','Nokia 6700 Classic','Nokia 6303 Classic','Nokia 6300','Nokia 2700 Classic','Nokia 2730 Classic','Nokia 5310 XpressMusic','Nokia 5130 XpressMusic','Nokia 2690','Nokia 2330 Classic','Nokia 2220 Slide','Nokia 1616','Nokia 1208'],
    'Teléfono|ASUS': ['ASUS ROG Phone 7 Ultimate','ASUS ROG Phone 7','ASUS Zenfone 10','ASUS ROG Phone 8','ASUS ROG Phone 8 Pro','ASUS ROG Phone 9','ASUS ROG Phone 9 Pro','ASUS Zenfone 11 Ultra','ASUS Zenfone 12 Ultra','ASUS ROG Phone 6','ASUS ROG Phone 6 Pro','ASUS ROG Phone 6D','ASUS ROG Phone 6D Ultimate','ASUS Zenfone 9','ASUS ROG Phone 5','ASUS ROG Phone 5s','ASUS ROG Phone 5s Pro','ASUS Zenfone 8','ASUS Zenfone 8 Flip','ASUS Zenfone 7 Pro','ASUS Zenfone 7','ASUS ROG Phone II','ASUS ROG Phone','ASUS Zenfone 6','ASUS Zenfone 5Z','ASUS Zenfone 5','ASUS Zenfone 4 Pro','ASUS Zenfone 4','ASUS Zenfone Max Pro (M2)','ASUS Zenfone Max Pro (M1)','ASUS Zenfone Max Plus (M1)''ASUS Zenfone 6 (2014)','ASUS Zenfone 5 (2014)','ASUS Zenfone 4 (2014)','ASUS PadFone S','ASUS PadFone mini'],
    'Teléfono|Sony': ['Sony Xperia 1 V','Sony Xperia 5 V','Sony Xperia 10 V','Sony Xperia 1 VI','Sony Xperia 1 VII','Sony Xperia 1 VIII','Sony Xperia 10 VI','Sony Xperia 10 VII','Sony Xperia 1 IV','Sony Xperia 5 IV','Sony Xperia 10 IV','Sony Xperia Ace III','Sony Xperia 1 III','Sony Xperia 5 III','Sony Xperia 10 III','Sony Xperia Pro-I','Sony Xperia 1 II','Sony Xperia 5 II','Sony Xperia 1','Sony Xperia 5','Sony Xperia 10 Plus','Sony Xperia 10','Sony Xperia XZ3','Sony Xperia XZ2 Premium','Sony Xperia XZ2 Compact','Sony Xperia XZ2','Sony Xperia XZ1','Sony Xperia XZ1 Compact','Sony Xperia XA2 Ultra','Sony Xperia XA2','Sony Xperia XA1 Plus','Sony Xperia XA1','Sony Xperia L3','Sony Xperia L2''Sony Xperia Z3','Sony Xperia Z3 Compact','Sony Xperia Z2','Sony Xperia Z1','Sony Xperia Z1 Compact','Sony Xperia Z Ultra','Sony Xperia Z','Sony Xperia ZL','Sony Xperia ZR','Sony Xperia M2','Sony Xperia M','Sony Xperia E3','Sony Xperia C3','Sony Xperia C','Sony Xperia T3','Sony Xperia T2 Ultra','Sony Xperia SP','Sony Xperia L','Sony Xperia S','Sony Xperia P','Sony Xperia U','Sony Xperia go','Sony Xperia sola','Sony Xperia tipo','Sony Ericsson Xperia X10','Sony Ericsson Xperia X10 mini','Sony Ericsson Xperia X10 mini pro','Sony Ericsson Xperia X8','Sony Ericsson Xperia Arc','Sony Ericsson Xperia Arc S','Sony Ericsson Xperia Neo','Sony Ericsson Xperia Neo V','Sony Ericsson Xperia Play','Sony Ericsson Xperia Pro','Sony Ericsson Xperia Ray','Sony Ericsson Xperia Active','Sony Ericsson Xperia Mini','Sony Ericsson Xperia Mini Pro','Sony Ericsson Xperia S','Sony Ericsson Xperia P','Sony Ericsson Xperia U','Sony Ericsson Xperia go','Sony Ericsson Xperia ion','Sony Ericsson Xperia J','Sony Ericsson Xperia T','Sony Ericsson Xperia V','Sony Ericsson Xperia Z','Sony Ericsson Xperia ZL','Sony Ericsson Xperia SP','Sony Ericsson Xperia L','Sony Ericsson Xperia M','Sony Ericsson Xperia E'],
    'Teléfono|TCL': ['TCL 40 NXTPAPER','TCL 40 XL','TCL 40 X 5G','TCL 40 XE 5G','TCL 40 SE','TCL 50 5G','TCL 50 Pro Nxtpaper','TCL 60 SE','TCL 60 NXTPAPER','TCL 60 XE NXTPAPER','TCL 30','TCL 30+','TCL 30 5G','TCL 30 SE','TCL 30E','TCL 30 XL','TCL 20 Pro 5G','TCL 20 5G','TCL 20 SE','TCL 20L+','TCL 20L','TCL 20S','TCL 20B','TCL 20Y','TCL 20E','TCL Plex','TCL 10 Pro','TCL 10L','TCL 10 SE''TCL Idol 3','TCL Idol 2','TCL Hero 2','TCL S720','TCL S960','TCL S950','TCL S500','TCL Pop'],
    'Teléfono|itel': ['itel S23+','itel S23','itel P55 5G','itel A70','itel A60s','itel P40+','itel S24','itel S25','itel S25 Ultra','itel A80','itel A90','itel City 100','itel P65','itel A60','itel A49','itel A27','itel A23S','itel P38','itel P38 Pro','itel S18','itel Vision 3','itel Vision 3 Turbo','itel S17','itel A58','itel A58 Pro','itel A56','itel A56 Pro','itel P37','itel P37 Pro','itel Vision 2','itel Vision 2s','itel A23 Pro','itel S15','itel S15 Pro','itel A55','itel A46','itel A44','itel A44 Pro','itel A32F','itel P33','itel P32','itel P31','itel A22','itel A15','itel A14','itel A11''itel it1400','itel it1500'],
    'Teléfono|HTC': ['HTC One M8','HTC One M7','HTC One mini 2','HTC One mini','HTC One Max','HTC Desire 820','HTC Desire 816','HTC Desire 610','HTC Desire 510','HTC Desire 620','HTC Desire 500','HTC Desire 300','HTC Desire 601','HTC Desire 700','HTC Desire 501','HTC Butterfly S','HTC Butterfly','HTC Windows Phone 8X','HTC HD2','HTC HD7','HTC 7 Mozart','HTC 7 Trophy','HTC 7 Pro','HTC 8S','HTC One X','HTC One X+','HTC One S','HTC One V','HTC Sensation','HTC Sensation XE','HTC Sensation XL','HTC Evo 3D','HTC Evo 4G','HTC Desire HD','HTC Desire S','HTC Desire Z','HTC Desire','HTC Wildfire','HTC Wildfire S','HTC Incredible S','HTC ThunderBolt','HTC Rezound','HTC Amaze 4G','HTC Titan','HTC Radar','HTC ChaCha','HTC Salsa','HTC Explorer','HTC Rhyme','HTC Gratia','HTC Legend','HTC Hero','HTC Magic','HTC Dream'],
    'Teléfono|LG': ['LG G3','LG G2','LG G2 mini','LG G Flex','LG G Pro 2','LG G Pro','LG L90','LG L70','LG L40','LG L65','LG L80','LG L Bello','LG L Fino','LG Optimus G','LG Optimus G Pro','LG Optimus L9 II','LG Optimus L7 II','LG Optimus L5 II','LG Nexus 5','LG Nexus 4','LG Optimus 2X','LG Optimus 3D','LG Optimus 3D Max','LG Optimus Black','LG Optimus 4X HD','LG Optimus Vu','LG Optimus Vu II','LG Optimus L3','LG Optimus L3 II','LG Optimus L5','LG Optimus L5 II','LG Optimus L7','LG Optimus L7 II','LG Optimus L9','LG Optimus L9 II','LG Optimus Hub','LG Optimus Sol','LG Optimus Net','LG Optimus One','LG Optimus Chic','LG Optimus Me','LG P500','LG P350'],
    'Teléfono|BlackBerry': ['BlackBerry Passport','BlackBerry Classic','BlackBerry Z30','BlackBerry Z10','BlackBerry Q10','BlackBerry Q5','BlackBerry Z3','BlackBerry Porsche Design P\'9983','BlackBerry Curve 9320','BlackBerry Curve 9360','BlackBerry Bold 9900','BlackBerry Bold 9790','BlackBerry Torch 9810','BlackBerry Torch 9860','BlackBerry Bold 9000','BlackBerry Bold 9650','BlackBerry Bold 9700','BlackBerry Bold 9780','BlackBerry Curve 8520','BlackBerry Curve 8530','BlackBerry Curve 8900','BlackBerry Curve 9300','BlackBerry Curve 9380','BlackBerry Torch 9800','BlackBerry Torch 9850','BlackBerry Storm 2 9550','BlackBerry Pearl 3G 9100','BlackBerry Pearl 9105'],
    'Teléfono|Lenovo': ['Lenovo Vibe Z2 Pro','Lenovo Vibe Z2','Lenovo Vibe X2','Lenovo Vibe X','Lenovo A6000','Lenovo A536','Lenovo S850','Lenovo S860','Lenovo P780','Lenovo P770','Lenovo P700i','Lenovo A820','Lenovo A390','Lenovo LePhone','Lenovo K800','Lenovo K900','Lenovo A60','Lenovo A65','Lenovo A750','Lenovo P700','Lenovo P770','Lenovo S880','Lenovo S890','Lenovo S920','Lenovo A830','Lenovo A850'],
    'Teléfono|Alcatel': ['Alcatel OneTouch Idol 3','Alcatel OneTouch Idol 2','Alcatel OneTouch Idol X+','Alcatel OneTouch Hero 2','Alcatel OneTouch Pop S3','Alcatel OneTouch Pop C7','Alcatel OneTouch Pop C3','Alcatel OneTouch Fire E','Alcatel OT-990','Alcatel OT-995','Alcatel OT-918','Alcatel OT-908','Alcatel OT-980','Alcatel OT-880','Alcatel OT-890','Alcatel OT-991','Alcatel OT-993','Alcatel OT-997','Alcatel OneTouch 918','Alcatel OneTouch 991','Alcatel OneTouch 995','Alcatel OneTouch Idol','Alcatel OneTouch Idol Ultra','Alcatel OneTouch Scribe HD'],
    'Teléfono|Meizu': ['Meizu MX4 Pro','Meizu MX4','Meizu MX3','Meizu MX2','Meizu M1 Note','Meizu M1'],
    'Teléfono|Microsoft': ['Microsoft Lumia 535'],
    'Teléfono|BLU': ['BLU Vivo IV','BLU Life Pure XL','BLU Life Pure','BLU Studio 7.0','BLU Studio 5.0','BLU Dash 5.0','BLU Advance 4.0'],
  };
  final batch = db.batch();
  for (final entry in catalog.entries) {
    final parts = entry.key.split('|');
    final type = parts[0];
    final brand = parts[1];
    final models = _sortedDeviceModels(brand, entry.value);
    for (var index = 0; index < models.length; index++) {
      batch.insert('device_catalog', {
        'device_type': type, 'brand': brand,
        'model': models[index], 'sort_order': index,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      batch.update('device_catalog', {'sort_order': index},
        where: 'device_type=? AND brand=? AND model=?',
        whereArgs: [type, brand, models[index]]);
    }
  }
  await batch.commit(noResult: true);
}

Future<void> _createInventoryPriceHistoryTable(DatabaseExecutor db) async {
  await db.execute('''CREATE TABLE IF NOT EXISTS inventory_price_history(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    inventory_item_id INTEGER NOT NULL,
    old_price REAL NOT NULL,
    new_price REAL NOT NULL,
    changed_by INTEGER,
    reason TEXT NOT NULL,
    created_at TEXT NOT NULL,
    FOREIGN KEY(inventory_item_id) REFERENCES inventory_items(id) ON DELETE CASCADE,
    FOREIGN KEY(changed_by) REFERENCES users(id)
  )''');
  await db.execute('CREATE INDEX IF NOT EXISTS idx_inventory_price_history_item ON inventory_price_history(inventory_item_id, created_at DESC)');
}

Future<void> _createAppNotificationsTable(DatabaseExecutor db) async {
  await db.execute('''CREATE TABLE IF NOT EXISTS app_notifications(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    event_key TEXT NOT NULL UNIQUE,
    type TEXT NOT NULL,
    title TEXT NOT NULL,
    message TEXT NOT NULL,
    severity TEXT NOT NULL DEFAULT 'INFO',
    target_view TEXT NOT NULL,
    target_id INTEGER,
    required_permission TEXT NOT NULL DEFAULT 'dashboard.view',
    created_at TEXT NOT NULL,
    read_at TEXT,
    resolved_at TEXT
  )''');
  await db.execute('CREATE INDEX IF NOT EXISTS idx_app_notifications_active ON app_notifications(resolved_at, read_at, created_at)');
}

Future<void> _createPosDraftTicketsTable(DatabaseExecutor db) async {
  await db.execute('''CREATE TABLE IF NOT EXISTS pos_draft_tickets(
    id TEXT PRIMARY KEY,
    payload_json TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )''');
  await db.execute('CREATE INDEX IF NOT EXISTS idx_pos_draft_tickets_updated ON pos_draft_tickets(updated_at DESC)');
}

Future<void> _createOrderRefundTable(DatabaseExecutor db) async {
  await db.execute('''CREATE TABLE IF NOT EXISTS order_refunds(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    order_id INTEGER NOT NULL,
    amount REAL NOT NULL,
    method TEXT NOT NULL,
    reason TEXT NOT NULL,
    created_at TEXT NOT NULL,
    FOREIGN KEY(order_id) REFERENCES service_orders(id) ON DELETE CASCADE
  )''');
  await db.execute('CREATE INDEX IF NOT EXISTS idx_order_refunds_order ON order_refunds(order_id)');
}

Future<void> _createFinancialTables(DatabaseExecutor db) async {
  await db.execute('''CREATE TABLE IF NOT EXISTS sale_payments(
    id INTEGER PRIMARY KEY AUTOINCREMENT, sale_id INTEGER NOT NULL,
    method TEXT NOT NULL, amount REAL NOT NULL, reference TEXT DEFAULT '',
    created_at TEXT NOT NULL,
    FOREIGN KEY(sale_id) REFERENCES sales(id) ON DELETE CASCADE
  )''');
  await db.execute('''CREATE TABLE IF NOT EXISTS purchase_payments(
    id INTEGER PRIMARY KEY AUTOINCREMENT, purchase_id INTEGER NOT NULL,
    method TEXT NOT NULL, amount REAL NOT NULL, reference TEXT DEFAULT '',
    created_at TEXT NOT NULL,
    FOREIGN KEY(purchase_id) REFERENCES purchases(id) ON DELETE CASCADE
  )''');
  await db.execute('''CREATE TABLE IF NOT EXISTS sale_returns(
    id INTEGER PRIMARY KEY AUTOINCREMENT, sale_id INTEGER NOT NULL,
    amount REAL NOT NULL, refund_method TEXT NOT NULL, reason TEXT NOT NULL,
    created_at TEXT NOT NULL,
    FOREIGN KEY(sale_id) REFERENCES sales(id) ON DELETE CASCADE
  )''');
  await db.execute('''CREATE TABLE IF NOT EXISTS sale_return_items(
    id INTEGER PRIMARY KEY AUTOINCREMENT, return_id INTEGER NOT NULL,
    sale_item_id INTEGER NOT NULL, quantity REAL NOT NULL, amount REAL NOT NULL,
    FOREIGN KEY(return_id) REFERENCES sale_returns(id) ON DELETE CASCADE,
    FOREIGN KEY(sale_item_id) REFERENCES sale_items(id)
  )''');
  await db.execute('''CREATE TABLE IF NOT EXISTS purchase_returns(
    id INTEGER PRIMARY KEY AUTOINCREMENT, purchase_id INTEGER NOT NULL,
    amount REAL NOT NULL, cash_refund REAL NOT NULL DEFAULT 0,
    refund_method TEXT NOT NULL DEFAULT 'SALDO_PROVEEDOR',
    reason TEXT NOT NULL, created_at TEXT NOT NULL,
    FOREIGN KEY(purchase_id) REFERENCES purchases(id) ON DELETE CASCADE
  )''');
  await db.execute('''CREATE TABLE IF NOT EXISTS purchase_return_items(
    id INTEGER PRIMARY KEY AUTOINCREMENT, return_id INTEGER NOT NULL,
    purchase_item_id INTEGER NOT NULL, item_id INTEGER NOT NULL,
    quantity REAL NOT NULL, unit_cost REAL NOT NULL, line_total REAL NOT NULL,
    FOREIGN KEY(return_id) REFERENCES purchase_returns(id) ON DELETE CASCADE,
    FOREIGN KEY(purchase_item_id) REFERENCES purchase_items(id),
    FOREIGN KEY(item_id) REFERENCES inventory_items(id)
  )''');
  await db.execute('CREATE INDEX IF NOT EXISTS idx_sale_payments_sale ON sale_payments(sale_id)');
  await db.execute('CREATE INDEX IF NOT EXISTS idx_purchase_payments_purchase ON purchase_payments(purchase_id)');
  await db.execute('CREATE INDEX IF NOT EXISTS idx_sale_returns_sale ON sale_returns(sale_id)');
  await db.execute('CREATE INDEX IF NOT EXISTS idx_purchase_returns_purchase ON purchase_returns(purchase_id)');
}

Future<void> _createOrderPartsTable(DatabaseExecutor db) async {
  await db.execute('''CREATE TABLE order_parts(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    order_id INTEGER NOT NULL,
    item_id INTEGER NOT NULL,
    description TEXT NOT NULL,
    quantity REAL NOT NULL,
    unit_cost REAL NOT NULL,
    unit_price REAL NOT NULL,
    line_total REAL NOT NULL,
    created_at TEXT NOT NULL,
    FOREIGN KEY(order_id) REFERENCES service_orders(id) ON DELETE CASCADE,
    FOREIGN KEY(item_id) REFERENCES inventory_items(id)
  )''');
  await db.execute('CREATE INDEX idx_order_parts_order ON order_parts(order_id)');
}

Future<void> _createExternalOrderPartsTable(DatabaseExecutor db) async {
  await db.execute('''CREATE TABLE order_external_parts(
    id INTEGER PRIMARY KEY AUTOINCREMENT, order_id INTEGER NOT NULL,
    description TEXT NOT NULL, quantity REAL NOT NULL DEFAULT 1,
    supplier_id INTEGER, supplier_name TEXT NOT NULL DEFAULT '',
    unit_cost REAL NOT NULL DEFAULT 0, line_total REAL NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    FOREIGN KEY(order_id) REFERENCES service_orders(id) ON DELETE CASCADE,
    FOREIGN KEY(supplier_id) REFERENCES suppliers(id)
  )''');
  await db.execute('CREATE INDEX idx_order_external_parts_order ON order_external_parts(order_id)');
}

Future<void> _createPurchaseTables(DatabaseExecutor db) async {
  await db.execute('''CREATE TABLE suppliers(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    phone TEXT DEFAULT '',
    whatsapp TEXT DEFAULT '',
    email TEXT DEFAULT '',
    tax_id TEXT DEFAULT '',
    address TEXT DEFAULT '',
    notes TEXT DEFAULT '',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )''');
  await db.execute('''CREATE TABLE purchases(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    folio TEXT UNIQUE NOT NULL,
    supplier_id INTEGER NOT NULL,
    subtotal REAL NOT NULL,
    discount REAL NOT NULL DEFAULT 0,
    total REAL NOT NULL,
    paid REAL NOT NULL DEFAULT 0,
    payment_status TEXT NOT NULL DEFAULT 'PENDIENTE',
    status TEXT NOT NULL DEFAULT 'RECEIVED',
    payment_method TEXT NOT NULL DEFAULT 'EFECTIVO',
    notes TEXT DEFAULT '',
    received_at TEXT NOT NULL,
    created_at TEXT NOT NULL,
    FOREIGN KEY(supplier_id) REFERENCES suppliers(id)
  )''');
  await db.execute('''CREATE TABLE purchase_items(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    purchase_id INTEGER NOT NULL,
    item_id INTEGER NOT NULL,
    description TEXT NOT NULL,
    quantity REAL NOT NULL,
    received_quantity REAL NOT NULL DEFAULT 0,
    unit_cost REAL NOT NULL,
    line_total REAL NOT NULL,
    returned_quantity REAL NOT NULL DEFAULT 0,
    FOREIGN KEY(purchase_id) REFERENCES purchases(id) ON DELETE CASCADE,
    FOREIGN KEY(item_id) REFERENCES inventory_items(id)
  )''');
  await db.execute('CREATE INDEX idx_purchases_supplier ON purchases(supplier_id)');
  await db.execute('CREATE INDEX idx_purchases_created ON purchases(created_at)');
  await db.execute('CREATE INDEX idx_purchase_items_purchase ON purchase_items(purchase_id)');
}

Future<void> _createLecturaTables(DatabaseExecutor db) async {
  await db.execute('''CREATE TABLE IF NOT EXISTS lectura_entity_map(
    entity TEXT NOT NULL,
    local_id INTEGER NOT NULL,
    remote_id TEXT NOT NULL,
    last_sequence INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY(entity, local_id),
    UNIQUE(entity, remote_id)
  )''');
  await db.execute('''CREATE TABLE IF NOT EXISTS lectura_outbox_state(
    outbox_id INTEGER PRIMARY KEY,
    operation_id TEXT NOT NULL UNIQUE,
    base_sequence INTEGER NOT NULL DEFAULT 0,
    attempt_count INTEGER NOT NULL DEFAULT 0,
    last_error TEXT
  )''');
  await db.execute('''CREATE TABLE IF NOT EXISTS lectura_sync_state(
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
  )''');
  await db.execute('''CREATE TABLE IF NOT EXISTS lectura_inbox(
    sequence INTEGER PRIMARY KEY,
    entity_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    operation_id TEXT NOT NULL,
    action TEXT NOT NULL,
    payload_json TEXT NOT NULL,
    conflict INTEGER NOT NULL DEFAULT 0,
    reason TEXT NOT NULL,
    created_at TEXT NOT NULL,
    resolved_at TEXT
  )''');
  await db.execute('CREATE INDEX IF NOT EXISTS idx_lectura_inbox_unresolved ON lectura_inbox(resolved_at, sequence)');
}

class LocalStore {
  LocalStore._(this.db);
  final Database db;
  AuthUser? _authenticatedUser;
  DateTime? _lastActivityAt;
  EnterpriseIdentityService? _enterpriseIdentity;
  final ValueNotifier<int> dataRevision = ValueNotifier<int>(0);
  final ValueNotifier<int> syncRevision = ValueNotifier<int>(0);
  static const FlutterSecureStorage _orderCredentialStorage = FlutterSecureStorage();

  Future<void> saveOrderAccess(int orderId, String type, String value) async {
    if (type == 'none' || value.isEmpty) { await _orderCredentialStorage.delete(key: 'order_access_$orderId'); return; }
    await _orderCredentialStorage.write(key: 'order_access_$orderId', value: '$type:$value');
  }

  Future<Map<String,String>> orderAccess(int orderId) async {
    final raw = await _orderCredentialStorage.read(key: 'order_access_$orderId');
    if (raw == null || !raw.contains(':')) return {'type':'none','value':''};
    final split = raw.indexOf(':');
    return {'type':raw.substring(0,split),'value':raw.substring(split+1)};
  }

  void notifyDataChanged({bool requestSync = true}) {
    dataRevision.value++;
    if (requestSync) syncRevision.value++;
  }

  EnterpriseIdentityService? get enterpriseIdentity => _enterpriseIdentity;

  void setEnterpriseIdentityService(EnterpriseIdentityService? service) {
    _enterpriseIdentity = service;
  }
  AuthUser? get authenticatedUser => _authenticatedUser;

  void setAuthenticatedUser(AuthUser? user) {
    _authenticatedUser = user;
    _lastActivityAt = user == null ? null : DateTime.now();
  }

  bool registerActivity() {
    final last = _lastActivityAt;
    if (_authenticatedUser == null || last == null ||
        DateTime.now().difference(last) > AuthService.idleLifetime) {
      _authenticatedUser = null;
      _lastActivityAt = null;
      return false;
    }
    _lastActivityAt = DateTime.now();
    return true;
  }

  bool _hasUserPermission(AuthUser user, String permission) {
    // Compatibility for pre-migration in-memory identities and older callers.
    // Persisted custom profiles (including intentionally empty ones) remain
    // authoritative once their role is PERSONALIZADO.
    if (user.permissions.contains('*') || user.permissions.contains(permission)) {
      return true;
    }
    if (user.role == 'ENCARGADO' || user.role == 'TECNICO') {
      return AuthService.legacyRolePermissions[user.role]?.contains(permission) == true;
    }
    return false;
  }

  bool canAccess(String permission) {
    final user = _authenticatedUser;
    if (user == null) return false;
    if (user.role == 'ADMIN') return true;
    return user.permissions.contains(permission) ||
        ((user.role == 'ENCARGADO' || user.role == 'TECNICO') &&
         AuthService.legacyRolePermissions[user.role]?.contains(permission) == true);
  }

  void requirePermission(String permission) {
    final user = _authenticatedUser;
    final last = _lastActivityAt;
    if (user == null || last == null ||
        DateTime.now().difference(last) > AuthService.idleLifetime ||
        !(user.role == 'ADMIN' ||
          _hasUserPermission(user, permission))) {
      throw StateError('No tienes permiso para realizar esta operación.');
    }
  }

  static LocalStore? _instance;

  static Future<void> clearOrderAccessCredential(int orderId) async {
    try {
      await _orderCredentialStorage.delete(key: 'order_access_$orderId');
    } catch (_) {
      // Secure storage may be unavailable in tests or during platform teardown.
    }
  }

  static Future<LocalStore> open({
    String databaseName = 'eshokfix_mobile_v1.db',
    bool seedDemo = true,
  }) async {
    if (_instance != null) return _instance!;
    final root = await getDatabasesPath();
    final database = await openDatabase(
      p.join(root, databaseName),
      version: 38,
      onConfigure: (db) async { await db.execute('PRAGMA foreign_keys = ON'); },
      onCreate: (db, version) async {
        final batch = db.batch();
        batch.execute('''CREATE TABLE clients(
          id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, phone TEXT,
          whatsapp TEXT, secondary_phone TEXT DEFAULT '', email TEXT, address TEXT, notes TEXT,
          created_at TEXT NOT NULL, updated_at TEXT NOT NULL, is_demo INTEGER NOT NULL DEFAULT 0, active INTEGER NOT NULL DEFAULT 1)''');
        batch.execute('''CREATE TABLE devices(
          id INTEGER PRIMARY KEY AUTOINCREMENT, client_id INTEGER NOT NULL,
          brand TEXT, model TEXT, model_code TEXT DEFAULT '', device_type TEXT NOT NULL DEFAULT 'Teléfono', color TEXT, imei TEXT, serial TEXT,
          accessories TEXT, condition_note TEXT, notes TEXT, created_at TEXT NOT NULL,
          FOREIGN KEY(client_id) REFERENCES clients(id))''');
        batch.execute('''CREATE TABLE service_orders(
          id INTEGER PRIMARY KEY AUTOINCREMENT, folio TEXT UNIQUE NOT NULL,
          client_id INTEGER NOT NULL, device_id INTEGER, status TEXT NOT NULL,
          failure_description TEXT NOT NULL, service_name TEXT NOT NULL DEFAULT 'Diagnóstico', diagnosis TEXT DEFAULT '', technician TEXT DEFAULT '',
          received_at TEXT NOT NULL, estimated_delivery_at TEXT, delivered_at TEXT,
          labor REAL NOT NULL DEFAULT 0, parts_total REAL NOT NULL DEFAULT 0,
          discount REAL NOT NULL DEFAULT 0, total REAL NOT NULL DEFAULT 0,
          paid REAL NOT NULL DEFAULT 0, deposit REAL NOT NULL DEFAULT 0,
          refunded_total REAL NOT NULL DEFAULT 0,
          operational_stage TEXT NOT NULL DEFAULT '',
          warranty_days INTEGER NOT NULL DEFAULT 0,
          warranty_type_id TEXT DEFAULT '', warranty_type_name TEXT DEFAULT '',
          warranty_coverage TEXT DEFAULT '', warranty_claim_process TEXT DEFAULT '',
          warranty_resolution TEXT DEFAULT '', warranty_conditions TEXT DEFAULT '',
          notes TEXT DEFAULT '', is_demo INTEGER NOT NULL DEFAULT 0,
          authorization_status TEXT NOT NULL DEFAULT 'PENDING', authorized_at TEXT,
          authorized_by TEXT DEFAULT '', authorization_method TEXT DEFAULT '', authorization_note TEXT DEFAULT '',
          contact_type TEXT NOT NULL DEFAULT 'DIRECT', contact_phone TEXT DEFAULT '', pickup_time TEXT DEFAULT '',
          evidence_missing_categories TEXT NOT NULL DEFAULT '[]',
          evidence_notice_deleted_at TEXT, evidence_notice_deleted_by TEXT DEFAULT '', evidence_locked_at TEXT,
          materials_reviewed_at TEXT,
          FOREIGN KEY(client_id) REFERENCES clients(id), FOREIGN KEY(device_id) REFERENCES devices(id))''');
        batch.execute('''CREATE TABLE order_events(
          id INTEGER PRIMARY KEY AUTOINCREMENT, order_id INTEGER NOT NULL,
          from_status TEXT, to_status TEXT, description TEXT, created_at TEXT NOT NULL,
          actor TEXT DEFAULT 'Administrador', FOREIGN KEY(order_id) REFERENCES service_orders(id) ON DELETE CASCADE)''');
        batch.execute('''CREATE TABLE evidences(
          id INTEGER PRIMARY KEY AUTOINCREMENT, order_id INTEGER NOT NULL,
          file_path TEXT NOT NULL, caption TEXT DEFAULT '', kind TEXT DEFAULT 'photo', category TEXT NOT NULL DEFAULT 'GENERAL', created_at TEXT NOT NULL,
          FOREIGN KEY(order_id) REFERENCES service_orders(id) ON DELETE CASCADE)''');
        batch.execute('''CREATE TABLE extra_findings(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          order_id INTEGER NOT NULL,
          description TEXT NOT NULL,
          recommendation TEXT DEFAULT '',
          labor REAL NOT NULL DEFAULT 0,
          parts REAL NOT NULL DEFAULT 0,
          discount REAL NOT NULL DEFAULT 0,
          quote_total REAL NOT NULL DEFAULT 0,
          status TEXT NOT NULL DEFAULT 'PENDING',
          authorized_by TEXT DEFAULT '',
          authorization_method TEXT DEFAULT '',
          authorized_at TEXT,
          created_at TEXT NOT NULL,
          FOREIGN KEY(order_id) REFERENCES service_orders(id) ON DELETE CASCADE)''');
        batch.execute('''CREATE TABLE diagnostic_reports(
          id INTEGER PRIMARY KEY AUTOINCREMENT, order_id INTEGER NOT NULL,
          outcome TEXT NOT NULL, findings TEXT NOT NULL, recommendation TEXT DEFAULT '',
          proposed_service TEXT DEFAULT '', quote_labor REAL NOT NULL DEFAULT 0,
          quote_parts REAL NOT NULL DEFAULT 0, quote_discount REAL NOT NULL DEFAULT 0,
          quote_total REAL NOT NULL DEFAULT 0, report_status TEXT NOT NULL DEFAULT 'DRAFT',
          sent_at TEXT, created_at TEXT NOT NULL,
          FOREIGN KEY(order_id) REFERENCES service_orders(id) ON DELETE CASCADE)''');
        batch.execute('''CREATE TABLE payments(
          id INTEGER PRIMARY KEY AUTOINCREMENT, order_id INTEGER, amount REAL NOT NULL,
          method TEXT NOT NULL, reference TEXT DEFAULT '', notes TEXT DEFAULT '', created_at TEXT NOT NULL,
          FOREIGN KEY(order_id) REFERENCES service_orders(id))''');
        batch.execute('''CREATE TABLE inventory_items(
          id INTEGER PRIMARY KEY AUTOINCREMENT, sku TEXT UNIQUE, barcode TEXT DEFAULT '', name TEXT NOT NULL,
          category TEXT DEFAULT 'General', stock REAL NOT NULL DEFAULT 0,
          min_stock REAL NOT NULL DEFAULT 0, cost REAL NOT NULL DEFAULT 0,
          price REAL NOT NULL DEFAULT 0, location TEXT DEFAULT '', created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
          is_demo INTEGER NOT NULL DEFAULT 0, active INTEGER NOT NULL DEFAULT 1)''');
        batch.execute('''CREATE TABLE IF NOT EXISTS supplier_catalog_items(
          id INTEGER PRIMARY KEY AUTOINCREMENT, supplier_id INTEGER NOT NULL,
          sku TEXT DEFAULT '', barcode TEXT DEFAULT '', name TEXT NOT NULL,
          category TEXT DEFAULT 'General', stock REAL NOT NULL DEFAULT 0, cost REAL NOT NULL DEFAULT 0,
          markup_type TEXT NOT NULL DEFAULT 'PERCENT', markup_value REAL NOT NULL DEFAULT 0,
          active INTEGER NOT NULL DEFAULT 1, updated_at TEXT NOT NULL,
          FOREIGN KEY(supplier_id) REFERENCES suppliers(id) ON DELETE CASCADE)''');
        batch.execute('''CREATE TABLE inventory_movements(
          id INTEGER PRIMARY KEY AUTOINCREMENT, item_id INTEGER NOT NULL,
          movement_type TEXT NOT NULL, quantity REAL NOT NULL, reason TEXT DEFAULT '',
          related_order_id INTEGER, created_at TEXT NOT NULL,
          FOREIGN KEY(item_id) REFERENCES inventory_items(id))''');
        batch.execute('''CREATE TABLE sales(
          id INTEGER PRIMARY KEY AUTOINCREMENT, folio TEXT UNIQUE NOT NULL,
          client_id INTEGER, subtotal REAL NOT NULL, discount REAL NOT NULL DEFAULT 0,
          total REAL NOT NULL, payment_method TEXT NOT NULL, amount_paid REAL NOT NULL,
          status TEXT NOT NULL DEFAULT 'COMPLETED', refunded_total REAL NOT NULL DEFAULT 0,
          notes TEXT DEFAULT '', created_at TEXT NOT NULL,
          FOREIGN KEY(client_id) REFERENCES clients(id))''');
        batch.execute('''CREATE TABLE sale_items(
          id INTEGER PRIMARY KEY AUTOINCREMENT, sale_id INTEGER NOT NULL,
          item_id INTEGER, description TEXT NOT NULL, quantity REAL NOT NULL,
          unit_price REAL NOT NULL, unit_cost REAL NOT NULL DEFAULT 0, line_total REAL NOT NULL, returned_quantity REAL NOT NULL DEFAULT 0,
          FOREIGN KEY(sale_id) REFERENCES sales(id) ON DELETE CASCADE,
          FOREIGN KEY(item_id) REFERENCES inventory_items(id))''');
        batch.execute('''CREATE TABLE cash_movements(
          id INTEGER PRIMARY KEY AUTOINCREMENT, movement_type TEXT NOT NULL,
          amount REAL NOT NULL, concept TEXT NOT NULL, reference TEXT DEFAULT '',
          created_at TEXT NOT NULL, related_order_id INTEGER, related_sale_id INTEGER,
          payment_method TEXT NOT NULL DEFAULT 'EFECTIVO')''');
        batch.execute('''CREATE TABLE cash_cuts(
          id INTEGER PRIMARY KEY AUTOINCREMENT, opened_at TEXT NOT NULL,
          closed_at TEXT NOT NULL, expected REAL NOT NULL, counted REAL NOT NULL,
          difference REAL NOT NULL, notes TEXT DEFAULT '')''');
        batch.execute('''CREATE TABLE warranties(
          id INTEGER PRIMARY KEY AUTOINCREMENT, order_id INTEGER NOT NULL UNIQUE,
          starts_at TEXT NOT NULL, ends_at TEXT NOT NULL, days INTEGER NOT NULL,
          terms TEXT DEFAULT '', status TEXT NOT NULL DEFAULT 'VIGENTE',
          type_id TEXT DEFAULT '', type_name TEXT DEFAULT '', coverage TEXT DEFAULT '',
          claim_process TEXT DEFAULT '', resolution TEXT DEFAULT '', conditions TEXT DEFAULT '',
          FOREIGN KEY(order_id) REFERENCES service_orders(id))''');
        batch.execute('''CREATE TABLE deleted_order_history(
          id INTEGER PRIMARY KEY AUTOINCREMENT, original_order_id INTEGER NOT NULL,
          client_id INTEGER NOT NULL, device_id INTEGER, folio TEXT NOT NULL,
          client_name TEXT NOT NULL DEFAULT '', brand TEXT NOT NULL DEFAULT '',
          model TEXT NOT NULL DEFAULT '', imei TEXT NOT NULL DEFAULT '',
          service_name TEXT NOT NULL DEFAULT '', status TEXT NOT NULL DEFAULT '',
          failure_description TEXT NOT NULL DEFAULT '', received_at TEXT NOT NULL DEFAULT '',
          delivered_at TEXT NOT NULL DEFAULT '', total REAL NOT NULL DEFAULT 0,
          paid REAL NOT NULL DEFAULT 0, warranty_days INTEGER NOT NULL DEFAULT 0,
          warranty_starts_at TEXT NOT NULL DEFAULT '', warranty_ends_at TEXT NOT NULL DEFAULT '',
          warranty_terms TEXT NOT NULL DEFAULT '', warranty_type_name TEXT NOT NULL DEFAULT '',
          warranty_coverage TEXT NOT NULL DEFAULT '', warranty_claim_process TEXT NOT NULL DEFAULT '',
          warranty_resolution TEXT NOT NULL DEFAULT '', warranty_conditions TEXT NOT NULL DEFAULT '',
          deleted_at TEXT NOT NULL, purge_at TEXT NOT NULL)''');
        batch.execute('CREATE INDEX idx_deleted_order_history_client ON deleted_order_history(client_id, device_id, purge_at)');
        batch.execute('''CREATE TABLE users(
          id INTEGER PRIMARY KEY AUTOINCREMENT, username TEXT UNIQUE NOT NULL,
          display_name TEXT NOT NULL, role TEXT NOT NULL, permissions_json TEXT NOT NULL DEFAULT '[]', active INTEGER NOT NULL DEFAULT 1,
          password_salt TEXT DEFAULT '', password_hash TEXT DEFAULT '',
          enterprise_user_id TEXT, enterprise_deleted INTEGER NOT NULL DEFAULT 0,
          failed_attempts INTEGER NOT NULL DEFAULT 0, locked_until TEXT,
          last_login_at TEXT, created_at TEXT NOT NULL)''');
        batch.execute('''CREATE TABLE auth_sessions(
          id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER NOT NULL,
          token_hash TEXT NOT NULL UNIQUE, created_at TEXT NOT NULL,
          last_seen_at TEXT NOT NULL, expires_at TEXT NOT NULL, revoked_at TEXT,
          FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE)''');
        batch.execute('CREATE INDEX idx_auth_sessions_user ON auth_sessions(user_id, revoked_at)');
        batch.execute('CREATE UNIQUE INDEX idx_users_enterprise_id ON users(enterprise_user_id) WHERE enterprise_user_id IS NOT NULL');
        batch.execute('''CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)''');
        batch.execute('''CREATE TABLE audit_log(
          id INTEGER PRIMARY KEY AUTOINCREMENT, entity TEXT NOT NULL, entity_id INTEGER,
          action TEXT NOT NULL, detail TEXT DEFAULT '', created_at TEXT NOT NULL, actor TEXT DEFAULT 'Administrador')''');
        batch.execute('''CREATE TABLE sync_outbox(
          id INTEGER PRIMARY KEY AUTOINCREMENT, entity TEXT NOT NULL, entity_id INTEGER,
          operation TEXT NOT NULL, payload TEXT NOT NULL, created_at TEXT NOT NULL,
          sync_state TEXT NOT NULL DEFAULT 'LOCAL_ONLY')''');
        batch.execute('''CREATE TABLE whatsapp_events(
          id INTEGER PRIMARY KEY AUTOINCREMENT, order_id INTEGER NOT NULL,
          event_type TEXT NOT NULL, message TEXT NOT NULL, created_at TEXT NOT NULL,
          delivery_state TEXT NOT NULL DEFAULT 'PENDING_CONFIGURATION',
          FOREIGN KEY(order_id) REFERENCES service_orders(id))''');
        batch.execute('CREATE INDEX idx_orders_status ON service_orders(status)');
        batch.execute('CREATE INDEX idx_orders_client ON service_orders(client_id)');
        batch.execute('CREATE INDEX idx_events_order ON order_events(order_id, created_at)');
        batch.execute('CREATE INDEX idx_cash_created ON cash_movements(created_at)');
        batch.execute('CREATE INDEX idx_outbox_state ON sync_outbox(sync_state)');
        await batch.commit(noResult: true);
        await _createPurchaseTables(db);
        await _createOrderPartsTable(db);
        await _createExternalOrderPartsTable(db);
        await _createFinancialTables(db);
        await _createOrderRefundTable(db);
        await _createAppNotificationsTable(db);
        await _createInventoryPriceHistoryTable(db);
        await _createPosDraftTicketsTable(db);
        await db.execute("CREATE INDEX IF NOT EXISTS idx_inventory_barcode ON inventory_items(barcode)");
        await _createLecturaTables(db);
        await _createDeviceCatalogTable(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 38) {
          final clientColumns = await db.rawQuery('PRAGMA table_info(clients)');
          final hasActiveColumn = clientColumns.any(
            (column) => column['name'] == 'active',
          );
          if (!hasActiveColumn) {
            await db.execute(
              "ALTER TABLE clients ADD COLUMN active INTEGER NOT NULL DEFAULT 1",
            );
          }
        }
        if (oldVersion < 34) await _createDeviceCatalogTable(db);
        if (oldVersion < 35) await db.execute("ALTER TABLE devices ADD COLUMN model_code TEXT DEFAULT ''");
        if (oldVersion < 36) await db.execute("ALTER TABLE sale_items ADD COLUMN unit_cost REAL NOT NULL DEFAULT 0");
        if (oldVersion < 37) await db.execute("ALTER TABLE inventory_items ADD COLUMN active INTEGER NOT NULL DEFAULT 1");
        if (oldVersion < 2) {
          await _createPurchaseTables(db);
        }
        if (oldVersion < 3) {
          await _createOrderPartsTable(db);
        }
        if (oldVersion < 4) {
          await db.execute("ALTER TABLE service_orders ADD COLUMN authorization_status TEXT NOT NULL DEFAULT 'PENDING'");
          await db.execute("ALTER TABLE service_orders ADD COLUMN authorized_at TEXT");
          await db.execute("ALTER TABLE service_orders ADD COLUMN authorized_by TEXT DEFAULT ''");
          await db.execute("ALTER TABLE service_orders ADD COLUMN authorization_method TEXT DEFAULT ''");
          await db.execute("ALTER TABLE service_orders ADD COLUMN authorization_note TEXT DEFAULT ''");
        }
        if (oldVersion < 5) {
          await db.execute("ALTER TABLE cash_movements ADD COLUMN payment_method TEXT NOT NULL DEFAULT 'EFECTIVO'");
          await db.execute("UPDATE cash_movements SET payment_method=UPPER(reference) WHERE UPPER(COALESCE(reference,'')) IN ('TRANSFERENCIA','TARJETA','OTRO')");
        }
        if (oldVersion < 6) {
          await db.execute("ALTER TABLE sales ADD COLUMN status TEXT NOT NULL DEFAULT 'COMPLETED'");
          await db.execute("ALTER TABLE sales ADD COLUMN refunded_total REAL NOT NULL DEFAULT 0");
          await db.execute("ALTER TABLE sale_items ADD COLUMN returned_quantity REAL NOT NULL DEFAULT 0");
          if (oldVersion >= 2) {
            await db.execute("ALTER TABLE purchases ADD COLUMN status TEXT NOT NULL DEFAULT 'RECEIVED'");
            await db.execute("ALTER TABLE purchase_items ADD COLUMN returned_quantity REAL NOT NULL DEFAULT 0");
          }
          await _createFinancialTables(db);
          await db.execute("""INSERT INTO sale_payments(sale_id, method, amount, reference, created_at)
            SELECT id, payment_method, amount_paid, '', created_at FROM sales WHERE amount_paid > 0""");
          await db.execute("""INSERT INTO purchase_payments(purchase_id, method, amount, reference, created_at)
            SELECT id, payment_method, paid, 'Registro histórico migrado', created_at
            FROM purchases WHERE paid > 0""");
        }
        if (oldVersion < 7) {
          await db.execute("ALTER TABLE service_orders ADD COLUMN refunded_total REAL NOT NULL DEFAULT 0");
          await _createOrderRefundTable(db);
        }
        if (oldVersion < 8 && oldVersion >= 2) {
          await db.execute("ALTER TABLE purchase_items ADD COLUMN received_quantity REAL NOT NULL DEFAULT 0");
          await db.execute("UPDATE purchase_items SET received_quantity=quantity");
        }
        if (oldVersion < 9) {
          await db.execute("ALTER TABLE users ADD COLUMN password_salt TEXT DEFAULT ''");
          await db.execute("ALTER TABLE users ADD COLUMN password_hash TEXT DEFAULT ''");
          await db.execute("ALTER TABLE users ADD COLUMN failed_attempts INTEGER NOT NULL DEFAULT 0");
          await db.execute("ALTER TABLE users ADD COLUMN locked_until TEXT");
          await db.execute("ALTER TABLE users ADD COLUMN last_login_at TEXT");
          await db.execute('''CREATE TABLE auth_sessions(
            id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER NOT NULL,
            token_hash TEXT NOT NULL UNIQUE, created_at TEXT NOT NULL,
            last_seen_at TEXT NOT NULL, expires_at TEXT NOT NULL, revoked_at TEXT,
            FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE)''');
          await db.execute('CREATE INDEX idx_auth_sessions_user ON auth_sessions(user_id, revoked_at)');
        }
        if (oldVersion < 10) {
          await _createAppNotificationsTable(db);
        }
        if (oldVersion < 11) {
          await _createInventoryPriceHistoryTable(db);
        }
        if (oldVersion < 12) {
          await db.execute("ALTER TABLE inventory_items ADD COLUMN barcode TEXT DEFAULT ''");
          await db.execute("CREATE INDEX IF NOT EXISTS idx_inventory_barcode ON inventory_items(barcode)");
        }
        if (oldVersion < 13) {
          await _createPosDraftTicketsTable(db);
        }
        if (oldVersion < 14) {
          await _createLecturaTables(db);
        }
        if (oldVersion < 16) {
          await db.execute("ALTER TABLE service_orders ADD COLUMN service_name TEXT NOT NULL DEFAULT 'Diagnóstico'");
        }
        if (oldVersion < 23) {
          await db.execute('ALTER TABLE service_orders ADD COLUMN materials_reviewed_at TEXT');
          await _createExternalOrderPartsTable(db);
        }
        if (oldVersion < 26) {
          await db.execute("ALTER TABLE devices ADD COLUMN device_type TEXT NOT NULL DEFAULT 'Teléfono'");
        }
        if (oldVersion < 28) {
          await db.execute("ALTER TABLE clients ADD COLUMN secondary_phone TEXT NOT NULL DEFAULT ''");
          await db.execute("ALTER TABLE service_orders ADD COLUMN contact_type TEXT NOT NULL DEFAULT 'DIRECT'");
          await db.execute("ALTER TABLE service_orders ADD COLUMN contact_phone TEXT NOT NULL DEFAULT ''");
          await db.execute("ALTER TABLE service_orders ADD COLUMN pickup_time TEXT NOT NULL DEFAULT ''");
        }
        if (oldVersion < 27) {
          await db.execute("ALTER TABLE inventory_items ADD COLUMN created_at TEXT NOT NULL DEFAULT ''");
          await db.execute("UPDATE inventory_items SET created_at=updated_at WHERE created_at='' ");
          await db.execute("CREATE INDEX IF NOT EXISTS idx_inventory_created ON inventory_items(created_at)");
        }
        if (oldVersion < 25) {
          await db.execute('''CREATE TABLE deleted_order_history(
            id INTEGER PRIMARY KEY AUTOINCREMENT, original_order_id INTEGER NOT NULL,
            client_id INTEGER NOT NULL, device_id INTEGER, folio TEXT NOT NULL,
            client_name TEXT NOT NULL DEFAULT '', brand TEXT NOT NULL DEFAULT '',
            model TEXT NOT NULL DEFAULT '', imei TEXT NOT NULL DEFAULT '',
            service_name TEXT NOT NULL DEFAULT '', status TEXT NOT NULL DEFAULT '',
            failure_description TEXT NOT NULL DEFAULT '', received_at TEXT NOT NULL DEFAULT '',
            delivered_at TEXT NOT NULL DEFAULT '', total REAL NOT NULL DEFAULT 0,
            paid REAL NOT NULL DEFAULT 0, warranty_days INTEGER NOT NULL DEFAULT 0,
            warranty_starts_at TEXT NOT NULL DEFAULT '', warranty_ends_at TEXT NOT NULL DEFAULT '',
            warranty_terms TEXT NOT NULL DEFAULT '', warranty_type_name TEXT NOT NULL DEFAULT '',
            warranty_coverage TEXT NOT NULL DEFAULT '', warranty_claim_process TEXT NOT NULL DEFAULT '',
            warranty_resolution TEXT NOT NULL DEFAULT '', warranty_conditions TEXT NOT NULL DEFAULT '',
            deleted_at TEXT NOT NULL, purge_at TEXT NOT NULL)''');
          await db.execute('CREATE INDEX idx_deleted_order_history_client ON deleted_order_history(client_id, device_id, purge_at)');
        }
        if (oldVersion < 24) {
          await db.execute('''CREATE TABLE IF NOT EXISTS supplier_catalog_items(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            supplier_id INTEGER NOT NULL,
            sku TEXT DEFAULT '', barcode TEXT DEFAULT '',
            name TEXT NOT NULL, category TEXT DEFAULT 'General',
            stock REAL NOT NULL DEFAULT 0, cost REAL NOT NULL DEFAULT 0,
            markup_type TEXT NOT NULL DEFAULT 'PERCENT',
            markup_value REAL NOT NULL DEFAULT 0,
            active INTEGER NOT NULL DEFAULT 1,
            updated_at TEXT NOT NULL,
            FOREIGN KEY(supplier_id) REFERENCES suppliers(id) ON DELETE CASCADE
          )''');
          await db.execute('CREATE INDEX IF NOT EXISTS idx_supplier_catalog_barcode ON supplier_catalog_items(barcode)');
          await db.execute('CREATE INDEX IF NOT EXISTS idx_supplier_catalog_supplier ON supplier_catalog_items(supplier_id)');
        }
        if (oldVersion < 22) {
          await db.execute("ALTER TABLE users ADD COLUMN permissions_json TEXT NOT NULL DEFAULT '[]'");
          final legacyUsers = await db.query('users', columns: ['id', 'role']);
          for (final user in legacyUsers) {
            final role = (user['role'] as String? ?? '').toUpperCase();
            final perms = role == 'ADMIN'
                ? <String>['*']
                : role == 'CAJA'
                    ? <String>[
                        'dashboard.view', 'clients.view', 'settings.read',
                        'orders.view', 'orders.pay', 'orders.payments.view',
                        'inventory.view', 'sales.view', 'sales.manage',
                        'cash.view', 'cash.manage', 'warranties.view',
                        'reports.view', 'reports.overview.view',
                        'reports.sales.view', 'reports.finance.view',
                      ]
                    : role == 'ENCARGADO'
                        ? <String>[
                            'dashboard.view', 'clients.view', 'clients.manage',
                            'clients.delete', 'orders.cancel', 'orders.view',
                            'orders.manage', 'orders.authorize', 'orders.pay',
                            'orders.payments.view', 'inventory.view',
                            'inventory.manage', 'inventory.cost.view',
                            'sales.view', 'sales.manage', 'cash.view',
                            'cash.manage', 'purchases.view', 'purchases.manage',
                            'warranties.view', 'reports.view', 'settings.read',
                            'settings.view', 'settings.manage', 'users.manage',
                          ]
                        : role == 'TECNICO'
                            ? <String>[
                                'dashboard.view', 'clients.view', 'clients.manage',
                                'settings.read', 'orders.view', 'orders.manage',
                                'orders.authorize', 'orders.payments.view',
                                'inventory.view', 'warranties.view',
                              ]
                            : <String>[];
            await db.update('users', {
              'permissions_json': jsonEncode(perms),
              if (role == 'ENCARGADO' || role == 'TECNICO') 'role': 'PERSONALIZADO',
            }, where: 'id=?', whereArgs: [user['id']]);
          }
        }
        if (oldVersion < 21) {
          await db.delete('settings', where: 'key=?', whereArgs: ['default_warranty_days']);
          await db.execute("ALTER TABLE service_orders ADD COLUMN warranty_type_id TEXT DEFAULT ''");
          await db.execute("ALTER TABLE service_orders ADD COLUMN warranty_type_name TEXT DEFAULT ''");
          await db.execute("ALTER TABLE service_orders ADD COLUMN warranty_coverage TEXT DEFAULT ''");
          await db.execute("ALTER TABLE service_orders ADD COLUMN warranty_claim_process TEXT DEFAULT ''");
          await db.execute("ALTER TABLE service_orders ADD COLUMN warranty_resolution TEXT DEFAULT ''");
          await db.execute("ALTER TABLE service_orders ADD COLUMN warranty_conditions TEXT DEFAULT ''");
          await db.execute("ALTER TABLE warranties ADD COLUMN type_id TEXT DEFAULT ''");
          await db.execute("ALTER TABLE warranties ADD COLUMN type_name TEXT DEFAULT ''");
          await db.execute("ALTER TABLE warranties ADD COLUMN coverage TEXT DEFAULT ''");
          await db.execute("ALTER TABLE warranties ADD COLUMN claim_process TEXT DEFAULT ''");
          await db.execute("ALTER TABLE warranties ADD COLUMN resolution TEXT DEFAULT ''");
          await db.execute("ALTER TABLE warranties ADD COLUMN conditions TEXT DEFAULT ''");
        }
        if (oldVersion < 20) {
          await db.execute("ALTER TABLE service_orders ADD COLUMN evidence_missing_categories TEXT NOT NULL DEFAULT '[]'");
          await db.execute("ALTER TABLE service_orders ADD COLUMN evidence_notice_deleted_at TEXT");
          await db.execute("ALTER TABLE service_orders ADD COLUMN evidence_notice_deleted_by TEXT DEFAULT ''");
          await db.execute("ALTER TABLE service_orders ADD COLUMN evidence_locked_at TEXT");
        }
        if (oldVersion < 19) {
          await db.execute('''CREATE TABLE extra_findings(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            order_id INTEGER NOT NULL,
            description TEXT NOT NULL,
            recommendation TEXT DEFAULT '',
            labor REAL NOT NULL DEFAULT 0,
            parts REAL NOT NULL DEFAULT 0,
            discount REAL NOT NULL DEFAULT 0,
            quote_total REAL NOT NULL DEFAULT 0,
            status TEXT NOT NULL DEFAULT 'PENDING',
            authorized_by TEXT DEFAULT '',
            authorization_method TEXT DEFAULT '',
            authorized_at TEXT,
            created_at TEXT NOT NULL,
            FOREIGN KEY(order_id) REFERENCES service_orders(id) ON DELETE CASCADE)''');
          if (oldVersion >= 18) {
          await db.execute('''
            INSERT INTO order_events(order_id, from_status, to_status, description, created_at)
            SELECT id, status, 'REPARACION',
              'Migración .0049: servicio preestablecido reconocido como preautorizado; trabajo iniciado.',
              strftime('%Y-%m-%dT%H:%M:%fZ','now')
            FROM service_orders
            WHERE lower(trim(service_name)) != lower('Diagnóstico')
              AND upper(status) IN ('RECIBIDO','REGISTRADO')
          ''');
          await db.execute('''
            UPDATE service_orders
            SET status='EN_REPARACION',
                authorization_status='APPROVED',
                authorized_at=COALESCE(authorized_at, received_at),
                authorized_by=CASE WHEN trim(COALESCE(authorized_by,''))='' THEN 'Preautorización por servicio seleccionado' ELSE authorized_by END,
                authorization_method=CASE WHEN trim(COALESCE(authorization_method,''))='' THEN 'SERVICIO_PREAUTORIZADO' ELSE authorization_method END,
                authorization_note=CASE WHEN trim(COALESCE(authorization_note,''))='' THEN 'Servicio preestablecido anterior a .0049; se conserva como trabajo preautorizado.' ELSE authorization_note END
            WHERE lower(trim(service_name)) != lower('Diagnóstico')
              AND upper(status) IN ('RECIBIDO','REGISTRADO')
          ''');
          await db.execute('''
            UPDATE service_orders
            SET authorization_status='APPROVED',
                authorized_at=COALESCE(authorized_at, received_at),
                authorized_by=CASE WHEN trim(COALESCE(authorized_by,''))='' THEN 'Preautorización por servicio seleccionado' ELSE authorized_by END,
                authorization_method=CASE WHEN trim(COALESCE(authorization_method,''))='' THEN 'SERVICIO_PREAUTORIZADO' ELSE authorization_method END,
                authorization_note=CASE WHEN trim(COALESCE(authorization_note,''))='' THEN 'Servicio preestablecido anterior a .0049; se conserva como trabajo preautorizado.' ELSE authorization_note END
            WHERE lower(trim(service_name)) != lower('Diagnóstico')
              AND upper(status) IN ('REPARACION','EN_REPARACION','ESPERA_REFACCION','PRUEBAS')
          ''');
          }
        }
        if (oldVersion < 18) {
          await db.execute("ALTER TABLE evidences ADD COLUMN category TEXT NOT NULL DEFAULT 'GENERAL'");
          await db.execute('''CREATE TABLE diagnostic_reports(
            id INTEGER PRIMARY KEY AUTOINCREMENT, order_id INTEGER NOT NULL,
            outcome TEXT NOT NULL, findings TEXT NOT NULL, recommendation TEXT DEFAULT '',
            proposed_service TEXT DEFAULT '', quote_labor REAL NOT NULL DEFAULT 0,
            quote_parts REAL NOT NULL DEFAULT 0, quote_discount REAL NOT NULL DEFAULT 0,
            quote_total REAL NOT NULL DEFAULT 0, report_status TEXT NOT NULL DEFAULT 'DRAFT',
            sent_at TEXT, created_at TEXT NOT NULL,
            FOREIGN KEY(order_id) REFERENCES service_orders(id) ON DELETE CASCADE)''');
        }
        if (oldVersion < 17) {
          await db.execute("ALTER TABLE service_orders ADD COLUMN operational_stage TEXT NOT NULL DEFAULT ''");
          await db.execute("""
            INSERT INTO sync_outbox(entity, entity_id, operation, payload, created_at)
            SELECT 'service_order', id, 'UPDATE', '{}', datetime('now')
            FROM service_orders
            WHERE status IN ('RECIBIDO','ESPERA_AUTORIZACION','ESPERA_REFACCION','REPARACION','PRUEBAS')
              AND NOT EXISTS (
                SELECT 1 FROM sync_outbox pending
                WHERE pending.entity='service_order'
                  AND pending.entity_id=service_orders.id
                  AND pending.sync_state IN ('LOCAL_ONLY','CONFLICT')
              )
          """);
          await db.execute("""
            UPDATE service_orders
            SET operational_stage = CASE status
              WHEN 'ESPERA_REFACCION' THEN 'ESPERA_REFACCION'
              WHEN 'PRUEBAS' THEN 'PRUEBAS'
              ELSE COALESCE(operational_stage, '')
            END,
            status = CASE status
              WHEN 'RECIBIDO' THEN 'REGISTRADO'
              WHEN 'ESPERA_AUTORIZACION' THEN 'ESPERANDO_AUTORIZACION'
              WHEN 'ESPERA_REFACCION' THEN 'EN_REPARACION'
              WHEN 'REPARACION' THEN 'EN_REPARACION'
              WHEN 'PRUEBAS' THEN 'EN_REPARACION'
              ELSE status
            END
            WHERE status IN ('RECIBIDO','ESPERA_AUTORIZACION','ESPERA_REFACCION','REPARACION','PRUEBAS')
          """);
        }
        if (oldVersion < 15) {
          await db.execute('ALTER TABLE users ADD COLUMN enterprise_user_id TEXT');
          await db.execute('ALTER TABLE users ADD COLUMN enterprise_deleted INTEGER NOT NULL DEFAULT 0');
          await db.execute('CREATE UNIQUE INDEX IF NOT EXISTS idx_users_enterprise_id ON users(enterprise_user_id) WHERE enterprise_user_id IS NOT NULL');
        }
      },
    );
    _instance = LocalStore._(database);
    await _instance!._seedIfEmpty(seedDemo: seedDemo);
    return _instance!;
  }

  Future<List<Map<String, Object?>>> posDraftTickets() async {
    requirePermission('sales.view');
    return db.query('pos_draft_tickets', orderBy: 'updated_at DESC');
  }

  Future<Map<String, Object?>?> posDraftTicket(String id) async {
    requirePermission('sales.view');
    final rows = await db.query('pos_draft_tickets', where: 'id=?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> savePosDraftTicket(String id, String payloadJson) async {
    requirePermission('sales.manage');
    await db.insert('pos_draft_tickets', {
      'id': id,
      'payload_json': payloadJson,
      'updated_at': _now(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deletePosDraftTicket(String id) async {
    requirePermission('sales.manage');
    await db.delete('pos_draft_tickets', where: 'id=?', whereArgs: [id]);
  }

  Future<void> close() async {
    dataRevision.dispose();
    syncRevision.dispose();
    await db.close();
    if (identical(_instance, this)) _instance = null;
  }

  Future<String?> exportBackup() async {
    requirePermission('settings.manage');
    await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
    final root = await getDatabasesPath();
    final source = File(p.join(root, 'eshokfix_mobile_v1.db'));
    if (!await source.exists()) throw StateError('No se encontró la base local de eShokFix.');
    final safeName = 'eShokFix-backup-${DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first}.db';
    return DatabaseBackupService().exportDatabase(
      sourcePath: source.path,
      suggestedName: safeName,
    );
  }

  Future<void> restoreBackup(String sourcePath) async {
    requirePermission('settings.manage');
    final source = File(sourcePath);
    if (!await source.exists() || await source.length() < 512) {
      throw ArgumentError('El archivo seleccionado no parece una copia de eShokFix.');
    }

    final verification = await openDatabase(
      source.path,
      readOnly: true,
      singleInstance: false,
    );
    try {
      final integrity = await verification.rawQuery('PRAGMA quick_check');
      final check = integrity.isEmpty ? '' : integrity.first.values.first.toString().toLowerCase();
      if (check != 'ok') throw StateError('La copia no pasó la verificación de integridad de SQLite.');
      final versionRows = await verification.rawQuery('PRAGMA user_version');
      final version = (versionRows.first.values.first as num).toInt();
      if (version < 1 || version > 36) {
        throw StateError('La versión de la copia ($version) no es compatible con esta app. La versión máxima admitida es 36.');
      }
      final requiredTables = await verification.rawQuery('''
        SELECT COUNT(*) total FROM sqlite_master
        WHERE type='table' AND name IN ('clients','service_orders','inventory_items','sales','settings')
      ''');
      if ((requiredTables.first['total'] as num).toInt() != 5) {
        throw StateError('La copia no contiene las tablas principales de eShokFix.');
      }
    } finally {
      await verification.close();
    }

    final root = await getDatabasesPath();
    final target = File(p.join(root, 'eshokfix_mobile_v1.db'));
    final staged = File('${target.path}.restore');
    final rollback = File('${target.path}.rollback');
    await source.copy(staged.path);
    await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
    await db.close();

    try {
      if (await rollback.exists()) await rollback.delete();
      if (await target.exists()) await target.rename(rollback.path);
      await staged.rename(target.path);
      _instance = null;
      await LocalStore.open();
      if (await rollback.exists()) await rollback.delete();
    } catch (error) {
      _instance = null;
      if (await target.exists()) await target.delete();
      if (await rollback.exists()) await rollback.rename(target.path);
      rethrow;
    } finally {
      if (await staged.exists()) await staged.delete();
    }
  }

  Future<void> importMultibranchDatabase(String sourcePath) async {
    requirePermission('settings.manage');
    final source = File(sourcePath);
    if (!await source.exists() || await source.length() < 512) {
      throw ArgumentError('No se encontró una base de datos recibida válida.');
    }

    final incoming = await openDatabase(
      source.path,
      readOnly: true,
      singleInstance: false,
    );
    late final List<String> tables;
    late final Map<String, List<String>> columnsByTable;
    late final Map<String, Set<String>> parentsByTable;
    try {
      final versionRows = await incoming.rawQuery('PRAGMA user_version');
      final version = (versionRows.first.values.first as num).toInt();
      if (![14, 16, 17].contains(version)) {
        throw StateError('La versión de la base recibida no coincide con esta aplicación.');
      }
      final integrity = await incoming.rawQuery('PRAGMA quick_check');
      if (integrity.isEmpty ||
          integrity.first.values.first.toString().toLowerCase() != 'ok') {
        throw StateError('La base recibida no pasó la verificación SQLite.');
      }

      final sourceRows = await incoming.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
      );
      final currentRows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
      );
      final sourceTables = sourceRows.map((row) => row['name'].toString()).toSet();
      final currentTables = currentRows.map((row) => row['name'].toString()).toSet();
      if (sourceTables.isEmpty ||
          !sourceTables.containsAll({
            'clients', 'service_orders', 'inventory_items', 'sales',
            'settings', 'evidences', 'users', 'auth_sessions',
          })) {
        throw StateError('La copia no contiene todos los módulos necesarios.');
      }
      if (sourceTables.length != currentTables.length ||
          !sourceTables.containsAll(currentTables)) {
        throw StateError('Las tablas de la copia no corresponden al esquema de esta versión.');
      }

      tables = sourceTables.toList()..sort();
      columnsByTable = {};
      parentsByTable = {};
      for (final table in tables) {
        if (!RegExp(r'^[A-Za-z0-9_]+$').hasMatch(table)) {
          throw StateError('La copia contiene un nombre de tabla no permitido.');
        }
        final incomingInfo = await incoming.rawQuery('PRAGMA table_info("$table")');
        final currentInfo = await db.rawQuery('PRAGMA table_info("$table")');
        final incomingColumns = incomingInfo.map((row) => row['name'].toString()).toList();
        final currentColumns = currentInfo.map((row) => row['name'].toString()).toList();
        if (incomingColumns.length != currentColumns.length ||
            !incomingColumns.toSet().containsAll(currentColumns)) {
          throw StateError('La estructura de la tabla $table es incompatible.');
        }
        if (incomingColumns.any((column) =>
            !RegExp(r'^[A-Za-z0-9_]+$').hasMatch(column))) {
          throw StateError('La copia contiene una columna no permitida.');
        }
        columnsByTable[table] = incomingColumns;
        final foreignKeys = await incoming.rawQuery('PRAGMA foreign_key_list("$table")');
        parentsByTable[table] = foreignKeys
            .map((row) => row['table'].toString())
            .where(sourceTables.contains)
            .toSet();
      }

      final activeAdmins = Sqflite.firstIntValue(await incoming.rawQuery(
        "SELECT COUNT(*) FROM users WHERE UPPER(role)='ADMIN' AND active=1",
      )) ?? 0;
      if (activeAdmins < 1) {
        throw StateError('La copia no contiene una cuenta administradora activa.');
      }
    } finally {
      await incoming.close();
    }

    final ordered = <String>[];
    final visited = <String>{};
    final visiting = <String>{};
    void visit(String table) {
      if (visited.contains(table) || visiting.contains(table)) return;
      visiting.add(table);
      for (final parent in parentsByTable[table] ?? const <String>{}) {
        visit(parent);
      }
      visiting.remove(table);
      visited.add(table);
      ordered.add(table);
    }
    for (final table in tables) {
      visit(table);
    }

    await db.execute('ATTACH DATABASE ? AS incoming', [source.path]);
    try {
      await db.transaction((tx) async {
        await tx.execute('PRAGMA defer_foreign_keys = ON');
        for (final table in ordered.reversed) {
          await tx.execute('DELETE FROM main."$table"');
        }
        for (final table in ordered) {
          // Authentication sessions are bound to a physical installation.
          if (table == 'auth_sessions') continue;
          final columns = columnsByTable[table]!;
          final quotedColumns = columns.map((column) => '"$column"').join(', ');
          await tx.execute(
            'INSERT INTO main."$table" ($quotedColumns) '
            'SELECT $quotedColumns FROM incoming."$table"',
          );
        }
        final violations = await tx.rawQuery('PRAGMA foreign_key_check');
        if (violations.isNotEmpty) {
          throw StateError('La copia contiene relaciones entre registros inválidas.');
        }
      });
    } finally {
      await db.execute('DETACH DATABASE incoming');
    }
    await db.rawQuery('PRAGMA optimize');
  }

  String _now() => DateTime.now().toIso8601String();
  String _moneyFolio(String prefix, int id) => '$prefix-${DateTime.now().year.toString().substring(2)}${DateTime.now().month.toString().padLeft(2, '0')}-${id.toString().padLeft(4, '0')}';

  Future<void> _seedIfEmpty({bool seedDemo = true}) async {
    // Enterprise branches intentionally start without demo clients or users.
    // Their settings table can therefore remain client-empty across launches.
    // Use a durable bootstrap marker and ignore existing default keys so every
    // app restart is safe and never attempts to insert shop_name twice.
    final initialized = Sqflite.firstIntValue(await db.rawQuery(
          "SELECT COUNT(*) FROM settings WHERE key='local_store_bootstrap_complete'",
        )) ??
        0;
    if (initialized > 0) return;

    final settingsCount =
        Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM settings')) ??
            0;
    final clientCount =
        Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM clients')) ??
            0;
    final userCount =
        Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM users')) ??
            0;
    final shouldSeedDemo =
        seedDemo && settingsCount == 0 && clientCount == 0 && userCount == 0;

    await db.transaction((tx) async {
      final now = _now();
      await tx.insert(
        'settings',
        {'key': 'shop_name', 'value': 'Computech · eShokFix'},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      await tx.insert(
        'settings',
        {'key': 'currency', 'value': 'MXN'},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      await tx.insert(
        'settings',
        {'key': 'demo_mode', 'value': seedDemo ? '1' : '0'},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );

      // Only a genuinely empty, first-run local database receives demo rows.
      // Existing enterprise branches and restored databases remain untouched.
      if (shouldSeedDemo) {
        await tx.insert('users', {
          'username': 'admin',
          'display_name': 'Administrador',
          'role': 'ADMIN',
          'active': 1,
          'created_at': now,
        });
        final clientId = await tx.insert('clients', {
          'name': 'Cliente de demostración',
          'phone': '8990000000',
          'whatsapp': '8990000000',
          'email': 'demo@eshokfix.local',
          'address': 'Registro de prueba',
          'notes': 'Datos ficticios para explorar la aplicación.',
          'created_at': now,
          'updated_at': now,
          'is_demo': 1,
        });
        final deviceId = await tx.insert('devices', {
          'client_id': clientId,
          'brand': 'Samsung',
          'model': 'Galaxy A26 5G',
          'color': 'Negro',
          'imei': '',
          'serial': '',
          'accessories': 'Equipo solamente',
          'condition_note': 'Pantalla con marcas de uso',
          'notes': 'Dispositivo demo',
          'created_at': now,
        });
        final orderId = await tx.insert('service_orders', {
          'folio': 'EF-DEMO-001',
          'client_id': clientId,
          'device_id': deviceId,
          'status': 'DIAGNOSTICO',
          'failure_description': 'No carga correctamente',
          'diagnosis': 'Revisar centro de carga y consumo.',
          'technician': 'Técnico demo',
          'received_at': now,
          'estimated_delivery_at':
              DateTime.now().add(const Duration(days: 2)).toIso8601String(),
          'labor': 350,
          'parts_total': 0,
          'discount': 0,
          'total': 350,
          'paid': 100,
          'deposit': 100,
          'warranty_days': 30,
          'notes':
              'Orden de demostración. No representa un cliente real.',
          'is_demo': 1,
        });
        await tx.insert('order_events', {
          'order_id': orderId,
          'from_status': null,
          'to_status': 'RECIBIDO',
          'description': 'Equipo recibido (demo)',
          'created_at': now,
        });
        await tx.insert('order_events', {
          'order_id': orderId,
          'from_status': 'RECIBIDO',
          'to_status': 'DIAGNOSTICO',
          'description': 'Diagnóstico iniciado (demo)',
          'created_at': now,
        });
        await tx.insert('inventory_items', {
          'sku': 'DEMO-USB-C',
          'name': 'Centro de carga USB-C (demo)',
          'category': 'Refacciones',
          'stock': 3,
          'min_stock': 2,
          'cost': 90,
          'price': 180,
          'location': 'A-01',
          'created_at': now,
          'updated_at': now,
          'is_demo': 1,
        });
        await tx.insert('inventory_items', {
          'sku': 'DEMO-CABLE',
          'name': 'Cable USB-C (demo)',
          'category': 'Accesorios',
          'stock': 8,
          'min_stock': 3,
          'cost': 35,
          'price': 90,
          'location': 'B-02',
          'created_at': now,
          'updated_at': now,
          'is_demo': 1,
        });
      }

      await tx.insert(
        'settings',
        {'key': 'local_store_bootstrap_complete', 'value': '1'},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    });
  }


  Future<void> _audit(String entity, int id, String action, String detail) async {
    await db.insert('audit_log', {
      'entity': entity,
      'entity_id': id,
      'action': action,
      'detail': detail,
      'created_at': _now(),
    });
  }

  Future<void> _outbox(String entity, int id, String operation, Map<String, Object?> payload) async {
    await db.insert('sync_outbox', {
      'entity': entity,
      'entity_id': id,
      'operation': operation,
      'payload': jsonEncode(payload),
      'created_at': _now(),
    });
    notifyDataChanged();
  }
}
