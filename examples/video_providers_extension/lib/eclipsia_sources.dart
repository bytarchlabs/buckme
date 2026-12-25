// Every Eclipsia source this extension ships, in provider-picker order.
//
// One entry per ported CloudStream plugin: add the source file in lib/ and
// list its class here. providers.dart turns each into an EclipsiaProvider
// on the shared TMDB catalog.

import 'eclipsia_framework.dart';
import 'eclipsia_bdix_cf.dart';
import 'eclipsia_bdix_df.dart';
import 'eclipsia_bdix_fh.dart';
import 'eclipsia_brellor.dart';
import 'eclipsia_durnel.dart';
import 'eclipsia_esvyl.dart';
import 'eclipsia_evyrith.dart';
import 'eclipsia_fastrion.dart';
import 'eclipsia_fendrix.dart';
import 'eclipsia_fjoral.dart';
import 'eclipsia_fyndra.dart';
import 'eclipsia_fyron.dart';
import 'eclipsia_gravix.dart';
import 'eclipsia_haylox.dart';
import 'eclipsia_hexion.dart';
import 'eclipsia_ilvyrel.dart';
import 'eclipsia_jhaeros.dart';
import 'eclipsia_jyniq.dart';
import 'eclipsia_karnis.dart';
import 'eclipsia_kethrax.dart';
import 'eclipsia_kolvyra.dart';
import 'eclipsia_kryxalia.dart';
import 'eclipsia_lenyr.dart';
import 'eclipsia_lyrin.dart';
import 'eclipsia_maelith.dart';
import 'eclipsia_mavonyx.dart';
import 'eclipsia_noctyx.dart';
import 'eclipsia_novus.dart';
import 'eclipsia_nyxora.dart';
import 'eclipsia_onyxia.dart';
import 'eclipsia_ozeris.dart';
import 'eclipsia_phraxis.dart';
import 'eclipsia_praxiel.dart';
import 'eclipsia_pynvix.dart';
import 'eclipsia_qorva.dart';
import 'eclipsia_quinox.dart';
import 'eclipsia_qyrvaen.dart';
import 'eclipsia_rylvane.dart';
import 'eclipsia_rynara.dart';
import 'eclipsia_solunix.dart';
import 'eclipsia_soryn.dart';
import 'eclipsia_svartok.dart';
import 'eclipsia_sylphera.dart';
import 'eclipsia_tyvrel.dart';
import 'eclipsia_vitrix.dart';
import 'eclipsia_vornix.dart';
import 'eclipsia_vyranel.dart';
import 'eclipsia_waelum.dart';
import 'eclipsia_wrenok.dart';
import 'eclipsia_xandril.dart';
import 'eclipsia_xylos.dart';
import 'eclipsia_zevran.dart';
import 'eclipsia_zyrvael.dart';

final List<ESource> kESources = <ESource>[
  BdixCfSource(),
  BdixDfSource(),
  BdixFhSource(),
  BrellorSource(),
  DurnelSource(),
  EsvylSource(),
  EvyrithSource(),
  FastrionSource(),
  FendrixSource(),
  FjoralSource(),
  FyndraSource(),
  FyronSource(),
  GravixSource(),
  HayloxSource(),
  HexionSource(),
  IlvyrelSource(),
  JhaerosSource(),
  JyniqSource(),
  KarnisSource(),
  KethraxSource(),
  KolvyraSource(),
  KryxaliaSource(),
  LenyrSource(),
  LyrinSource(),
  MaelithSource(),
  MavonyxSource(),
  NoctyxSource(),
  NovusSource(),
  NyxoraSource(),
  OnyxiaSource(),
  OzerisSource(),
  PhraxisSource(),
  PraxielSource(),
  PynvixSource(),
  QorvaSource(),
  QuinoxSource(),
  QyrvaenSource(),
  RylvaneSource(),
  RynaraSource(),
  SolunixSource(),
  SorynSource(),
  SvartokSource(),
  SylpheraSource(),
  TyvrelSource(),
  VitrixSource(),
  VornixSource(),
  VyranelSource(),
  WaelumSource(),
  WrenokSource(),
  XandrilSource(),
  XylosSource(),
  ZevranSource(),
  ZyrvaelSource(),
];

