import 'package:flutter/material.dart';

/// PetIconAssets — 原版水彩语义图标与角色资产（唯一来源）。
///
/// 来源：`F:\DSH工作区\Desgin\UI\Icon\asset-library-pack-2026-11-15`
/// - `v4-color-final/`：38 张原版暖棕细描边水彩图标（30 业务 + 8 UI）
/// - `extension-v2-gecko-v1/`：22 张扩展图标（6 异宠护理 + 9 动物头像 + 7 操作，守宫为 v1 钦定版）
/// - `animal-characters-v1/`：4 只全身萌宠角色插画（`assets/characters/`）
///
/// 规格：
/// - `assets/icons/` 下共 60 张透明 PNG，1x/2x/3x/4x = 56/112/168/224 px（预乘 Alpha 下采样）；
/// - `assets/characters/` 下共 4 张透明 PNG，1x/2x/3x = 180/360/540 px；
/// - 造型为原版水彩成品，不做二次染色。
abstract final class PetIconAssets {
  PetIconAssets._();

  static const String _base = 'assets/icons/';
  static const String _charBase = 'assets/characters/';

  // ── daily ──
  static const String hydration = '${_base}daily.hydration.png';
  static const String feeding = '${_base}daily.feeding.png';
  static const String urination = '${_base}daily.urination.png';
  static const String defecation = '${_base}daily.defecation.png';
  static const String walk = '${_base}daily.walk.png';
  static const String play = '${_base}daily.play.png';
  static const String sleep = '${_base}daily.sleep.png';

  // ── exotic（异宠专属 6 项，来自 extension-v2-gecko-v1）──
  static const String feather = '${_base}exotic.feather.png';
  static const String uvb = '${_base}exotic.uvb.png';
  static const String hay = '${_base}exotic.hay.png';
  static const String shedding = '${_base}exotic.shedding.png';
  static const String teeth = '${_base}exotic.teeth.png';
  static const String humidity = '${_base}exotic.humidity.png';

  // ── health ──
  static const String medication = '${_base}health.medication.png';
  static const String vaccine = '${_base}health.vaccine.png';
  static const String deworming = '${_base}health.deworming.png';
  static const String weight = '${_base}health.weight.png';
  static const String respiration = '${_base}health.respiration.png';
  static const String heartRate = '${_base}health.heart-rate.png';
  static const String visit = '${_base}health.visit.png';
  static const String treatment = '${_base}health.treatment.png';
  static const String checkup = '${_base}health.checkup.png';
  static const String symptom = '${_base}health.symptom.png';

  // ── care ──
  static const String bath = '${_base}care.bath.png';
  static const String toothbrushing = '${_base}care.toothbrushing.png';
  static const String nails = '${_base}care.nails.png';
  static const String groomingBrush = '${_base}care.grooming-brush.png';
  static const String grooming = '${_base}care.grooming.png';
  static const String waterChange = '${_base}care.water-change.png';
  static const String bowlWash = '${_base}care.bowl-wash.png';
  static const String litterClean = '${_base}care.litter-clean.png';

  // ── system / supplies ──
  static const String profile = '${_base}system.profile.png';
  static const String plan = '${_base}system.plan.png';
  static const String reminder = '${_base}system.reminder.png';
  static const String stats = '${_base}system.stats.png';
  static const String purchase = '${_base}supplies.purchase.png';

  // ── animal avatars（9 只水彩动物头像，彻底替代系统 3D Emoji）──
  static const String animalCat = '${_base}animal.cat.png';
  static const String animalDog = '${_base}animal.dog.png';
  static const String animalBird = '${_base}animal.bird.png';
  static const String animalRabbit = '${_base}animal.rabbit.png';
  static const String animalHamster = '${_base}animal.hamster.png';
  static const String animalLizard = '${_base}animal.lizard.png';
  static const String animalTurtle = '${_base}animal.turtle.png';
  static const String animalChicken = '${_base}animal.chicken.png';
  static const String animalDuck = '${_base}animal.duck.png';

  // ── ui（界面控件，v4 8 张 + extension 7 张 = 15 张）──
  static const String uiToday = '${_base}ui.today.png';
  static const String uiCalendar = '${_base}ui.calendar.png';
  static const String uiSettings = '${_base}ui.settings.png';
  static const String uiAdd = '${_base}ui.add.png';
  static const String uiAddPencil = '${_base}ui.add-pencil.png';
  static const String uiEdit = '${_base}ui.edit.png';
  static const String uiDelete = '${_base}ui.delete.png';
  static const String uiMinus = '${_base}ui.minus.png';
  static const String uiCamera = '${_base}ui.camera.png';
  static const String uiAlbum = '${_base}ui.album.png';
  static const String uiBack = '${_base}ui.back.png';
  static const String uiMore = '${_base}ui.more.png';
  static const String uiExpand = '${_base}ui.expand.png';
  static const String uiFilter = '${_base}ui.filter.png';
  static const String uiSave = '${_base}ui.save.png';

  // ── 全身萌宠角色插画（用于首页未上传照片时的主视觉展示）──
  static const String charCat = '${_charBase}char.cat.png';
  static const String charDog = '${_charBase}char.dog.png';
  static const String charParrot = '${_charBase}char.parrot.png';
  static const String charLizard = '${_charBase}char.lizard.png';

  /// 全部 36 张业务语义图标（含 6 张异宠专属图标）。
  static const List<String> all = <String>[
    hydration,
    feeding,
    urination,
    defecation,
    medication,
    vaccine,
    deworming,
    weight,
    respiration,
    heartRate,
    symptom,
    visit,
    checkup,
    treatment,
    bath,
    toothbrushing,
    nails,
    groomingBrush,
    grooming,
    waterChange,
    bowlWash,
    litterClean,
    purchase,
    profile,
    plan,
    reminder,
    stats,
    walk,
    play,
    sleep,
    feather,
    uvb,
    hay,
    shedding,
    teeth,
    humidity,
  ];

  /// 9 张水彩动物头像。
  static const List<String> animals = <String>[
    animalCat,
    animalDog,
    animalBird,
    animalRabbit,
    animalHamster,
    animalLizard,
    animalTurtle,
    animalChicken,
    animalDuck,
  ];

  /// 15 个界面操作图标。
  static const List<String> ui = <String>[
    uiToday,
    uiCalendar,
    uiSettings,
    uiAdd,
    uiAddPencil,
    uiEdit,
    uiDelete,
    uiMinus,
    uiCamera,
    uiAlbum,
    uiBack,
    uiMore,
    uiExpand,
    uiFilter,
    uiSave,
  ];

  /// `assets/icons/` 下全部 60 张 56px 基准图标（资源完整性测试遍历这一份）。
  static const List<String> allAssets = <String>[...all, ...animals, ...ui];

  /// 全部 4 张全身萌宠角色插画。
  static const List<String> allCharacters = <String>[
    charCat,
    charDog,
    charParrot,
    charLizard,
  ];
}

/// 图标尺寸档位。
abstract final class PetIconSize {
  PetIconSize._();

  static const double inline = 24;
  static const double button = 28;
  static const double hero = 40;
}

/// 语义图标组件。
class PetIcon extends StatelessWidget {
  const PetIcon(
    this.asset, {
    super.key,
    this.size = PetIconSize.inline,
    this.semanticLabel,
  });

  final String asset;
  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      asset,
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
      isAntiAlias: true,
      semanticLabel: semanticLabel,
      excludeFromSemantics: semanticLabel == null,
    );
  }
}

/// 业务指标 key → 原版水彩图标资源（含异宠 6 项，全量对号入座）。
String? petIconForMetric(String metricKey) {
  switch (metricKey) {
    case 'weight':
      return PetIconAssets.weight;
    case 'medication':
      return PetIconAssets.medication;
    case 'food':
      return PetIconAssets.feeding;
    case 'water':
      return PetIconAssets.hydration;
    case 'stool':
      return PetIconAssets.defecation;
    case 'urine':
      return PetIconAssets.urination;
    case 'companion':
      return PetIconAssets.play;
    case 'walk':
      return PetIconAssets.walk;
    case 'sleep':
      return PetIconAssets.sleep;
    case 'breath':
    case 'respiration':
      return PetIconAssets.respiration;
    case 'appetite':
      return PetIconAssets.feeding;
    case 'vomit':
      return PetIconAssets.symptom;
    case 'feather':
      return PetIconAssets.feather;
    case 'uvb':
      return PetIconAssets.uvb;
    case 'hay':
      return PetIconAssets.hay;
    case 'shedding':
      return PetIconAssets.shedding;
    case 'teeth':
      return PetIconAssets.teeth;
    case 'humidity':
      return PetIconAssets.humidity;
    case 'care':
      return PetIconAssets.groomingBrush;
    case 'event:visit':
      return PetIconAssets.visit;
    case 'event:exam':
      return PetIconAssets.checkup;
    case 'event:surgery':
      return PetIconAssets.treatment;
    case 'event:illness':
    case 'event:allergy':
    case 'event:symptom':
    case 'event:other':
      return PetIconAssets.symptom;
    case 'event:vaccine':
      return PetIconAssets.vaccine;
    case 'event:deworming':
      return PetIconAssets.deworming;
    default:
      return null;
  }
}

/// 今日记录流水行图标：护理记录按具体工具（洗澡/美容/刷牙/剪指甲等）精准映射，
/// 避免所有护理记录统一落回梳毛图标。
String? petIconForLog(String metric, String? valueEnum) {
  if (metric == 'care') {
    return switch (valueEnum) {
      'bath' => PetIconAssets.bath,
      'grooming' => PetIconAssets.grooming,
      'groom' => PetIconAssets.groomingBrush,
      'nails' => PetIconAssets.nails,
      'brush_teeth' => PetIconAssets.toothbrushing,
      'litter' => PetIconAssets.litterClean,
      'bowl' => PetIconAssets.bowlWash,
      'change_water' => PetIconAssets.waterChange,
      _ => PetIconAssets.groomingBrush,
    };
  }
  return petIconForMetric(metric);
}

/// 物种 code → 原版水彩动物头像资源。
String petAvatarAssetForSpecies(String species, {String? breed}) {
  final String b = (breed ?? '').toLowerCase();
  switch (species) {
    case 'dog':
      return PetIconAssets.animalDog;
    case 'bird':
      if (b.contains('鸡')) return PetIconAssets.animalChicken;
      if (b.contains('鸭')) return PetIconAssets.animalDuck;
      return PetIconAssets.animalBird;
    case 'rabbit':
      return PetIconAssets.animalRabbit;
    case 'rodent':
      return PetIconAssets.animalHamster;
    case 'reptile':
      if (b.contains('龟')) return PetIconAssets.animalTurtle;
      return PetIconAssets.animalLizard;
    case 'cat':
    default:
      return PetIconAssets.animalCat;
  }
}

/// 物种 code → 首页未传实拍照时的主视觉插画（优先使用全身萌宠角色）。
String petHeroCharacterForSpecies(String species, {String? breed}) {
  final String b = (breed ?? '').toLowerCase();
  switch (species) {
    case 'dog':
      return PetIconAssets.charDog;
    case 'bird':
      if (b.contains('鸡')) return PetIconAssets.animalChicken;
      if (b.contains('鸭')) return PetIconAssets.animalDuck;
      return PetIconAssets.charParrot;
    case 'rabbit':
      return PetIconAssets.animalRabbit;
    case 'rodent':
      return PetIconAssets.animalHamster;
    case 'reptile':
      if (b.contains('龟')) return PetIconAssets.animalTurtle;
      return PetIconAssets.charLizard;
    case 'cat':
    default:
      return PetIconAssets.charCat;
  }
}
