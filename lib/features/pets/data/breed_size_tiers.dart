// 生成来源：ai-team/runs/20261122-1616-batch1/BREED-SIZE-TIERS.md（v1.0，2026-11-22，业主拍板）
// 犬 80 个品种、猫 28 个品种；档位按区间中点归属，跨档说明见源文件备注列。
// 只用于内部推算（体重参考、喂食、老年判定），界面不展示档位，也不给用户选择。
import '../domain/size_tier.dart';

class BreedSizeEntry {
  const BreedSizeEntry({
    required this.en,
    required this.zh,
    required this.minKg,
    required this.maxKg,
    required this.tier,
  });

  final String en;
  final String zh;
  final double? minKg;
  final double? maxKg;
  final SizeTier tier;
}

/// 品种字符串 → 表内条目。只对犬猫有意义（裁决③：其他物种不做体型档）。
///
/// 用户是自由输入的，所以匹配按「归一化后相等 → 中文包含 → 英文包含」三级降级：
/// 先认「拉布拉多」「Labrador Retriever」，再认「拉布拉多犬」「labrador」。
BreedSizeEntry? findBreedSizeEntry({required String species, String? breed}) {
  final String raw = (breed ?? '').trim();
  if (raw.isEmpty) return null;
  final List<BreedSizeEntry> table = switch (species) {
    'dog' => kDogBreedSizeTiers,
    'cat' => kCatBreedSizeTiers,
    _ => const <BreedSizeEntry>[],
  };
  if (table.isEmpty) return null;
  final String key = _normalizeBreed(raw);
  if (key.isEmpty) return null;

  for (final BreedSizeEntry e in table) {
    if (_normalizeBreed(e.zh) == key || _normalizeBreed(e.en) == key) return e;
  }
  for (final BreedSizeEntry e in table) {
    final String zh = _normalizeBreed(e.zh);
    if (zh.isNotEmpty && (zh.contains(key) || key.contains(zh)) && key.length >= 2) {
      return e;
    }
  }
  for (final BreedSizeEntry e in table) {
    final String en = _normalizeBreed(e.en);
    if (en.isNotEmpty && (en.contains(key) || key.contains(en)) && key.length >= 4) {
      return e;
    }
  }
  return null;
}

/// 归一化：小写、去掉空格/连字符/中点、去掉末尾的「犬」「猫」。
String _normalizeBreed(String s) {
  var v = s.toLowerCase().replaceAll(RegExp(r'[\s\-_]'), '');
  for (final String suffix in const <String>['犬', '猫']) {
    if (v.length > suffix.length && v.endsWith(suffix)) {
      v = v.substring(0, v.length - suffix.length);
    }
  }
  return v;
}

/// 档位判定优先级（源文件 §5.2，命中即止）：
/// 1. 品种命中内置表 → 取表内档位；
/// 2. 表外品种/混血 → 按最近一次体重的公斤边界定档（[tierForWeightKg]）；
/// 3. 两者都没有 → null（功能降级，不允许拿 0 kg 推出「超小」）。
SizeTier? resolveSizeTier({
  required String species,
  String? breed,
  double? latestWeightKg,
}) {
  if (species != 'dog' && species != 'cat') return null;
  final BreedSizeEntry? hit = findBreedSizeEntry(species: species, breed: breed);
  if (hit != null) return hit.tier;
  return tierForWeightKg(latestWeightKg);
}

const List<BreedSizeEntry> kDogBreedSizeTiers = <BreedSizeEntry>[
  BreedSizeEntry(en: "Labrador Retriever", zh: "拉布拉多寻回犬", minKg: 24.9, maxKg: 36.3, tier: SizeTier.large),
  BreedSizeEntry(en: "Golden Retriever", zh: "金毛寻回犬", minKg: 24.9, maxKg: 34.0, tier: SizeTier.large),
  BreedSizeEntry(en: "English Springer Spaniel", zh: "英国史宾格犬", minKg: 18.1, maxKg: 24.9, tier: SizeTier.medium),
  BreedSizeEntry(en: "American Cocker Spaniel", zh: "美国可卡犬", minKg: 9.1, maxKg: 13.6, tier: SizeTier.medium),
  BreedSizeEntry(en: "English Cocker Spaniel", zh: "英国可卡犬", minKg: 11.8, maxKg: 15.4, tier: SizeTier.medium),
  BreedSizeEntry(en: "Irish Setter", zh: "爱尔兰雪达犬", minKg: 27.2, maxKg: 31.8, tier: SizeTier.large),
  BreedSizeEntry(en: "Gordon Setter", zh: "戈登雪达犬", minKg: 20.4, maxKg: 36.3, tier: SizeTier.large),
  BreedSizeEntry(en: "German Shorthaired Pointer", zh: "德国短毛指示犬", minKg: 20.4, maxKg: 31.8, tier: SizeTier.large),
  BreedSizeEntry(en: "Brittany", zh: "布列塔尼犬", minKg: 13.6, maxKg: 18.1, tier: SizeTier.medium),
  BreedSizeEntry(en: "Chesapeake Bay Retriever", zh: "切萨皮克湾寻回犬", minKg: 24.9, maxKg: 36.3, tier: SizeTier.large),
  BreedSizeEntry(en: "Flat-Coated Retriever", zh: "平毛寻回犬", minKg: 27.2, maxKg: 31.8, tier: SizeTier.large),
  BreedSizeEntry(en: "Vizsla", zh: "维兹拉犬", minKg: 24.9, maxKg: 27.2, tier: SizeTier.large),
  BreedSizeEntry(en: "Weimaraner", zh: "魏玛犬", minKg: 24.9, maxKg: 40.8, tier: SizeTier.large),
  BreedSizeEntry(en: "Pointer", zh: "英国指示犬", minKg: 20.0, maxKg: 34.0, tier: SizeTier.large),
  BreedSizeEntry(en: "Beagle", zh: "比格犬", minKg: 9.1, maxKg: 13.6, tier: SizeTier.medium),
  BreedSizeEntry(en: "Basset Hound", zh: "巴吉度猎犬", minKg: 18.1, maxKg: 29.5, tier: SizeTier.medium),
  BreedSizeEntry(en: "Bloodhound", zh: "寻血猎犬", minKg: 36.3, maxKg: 49.9, tier: SizeTier.giant),
  BreedSizeEntry(en: "Afghan Hound", zh: "阿富汗猎犬", minKg: 22.7, maxKg: 27.2, tier: SizeTier.medium),
  BreedSizeEntry(en: "Greyhound", zh: "灵缇", minKg: 27.2, maxKg: 31.8, tier: SizeTier.large),
  BreedSizeEntry(en: "Whippet", zh: "惠比特犬", minKg: 11.3, maxKg: 18.1, tier: SizeTier.medium),
  BreedSizeEntry(en: "Rhodesian Ridgeback", zh: "罗得西亚脊背犬", minKg: 31.8, maxKg: 38.6, tier: SizeTier.large),
  BreedSizeEntry(en: "Irish Wolfhound", zh: "爱尔兰猎狼犬", minKg: 47.6, maxKg: 54.4, tier: SizeTier.giant),
  BreedSizeEntry(en: "Dachshund", zh: "腊肠犬", minKg: 5.0, maxKg: 14.5, tier: SizeTier.small),
  BreedSizeEntry(en: "Rottweiler", zh: "罗威纳犬", minKg: 36.3, maxKg: 61.2, tier: SizeTier.giant),
  BreedSizeEntry(en: "Doberman Pinscher", zh: "杜宾犬", minKg: 27.2, maxKg: 45.4, tier: SizeTier.large),
  BreedSizeEntry(en: "Boxer", zh: "拳师犬", minKg: 29.5, maxKg: 36.3, tier: SizeTier.large),
  BreedSizeEntry(en: "Great Dane", zh: "大丹犬", minKg: 49.9, maxKg: 86.2, tier: SizeTier.giant),
  BreedSizeEntry(en: "Saint Bernard", zh: "圣伯纳犬", minKg: 54.4, maxKg: 81.6, tier: SizeTier.giant),
  BreedSizeEntry(en: "Bullmastiff", zh: "斗牛獒", minKg: 45.4, maxKg: 59.0, tier: SizeTier.giant),
  BreedSizeEntry(en: "Mastiff", zh: "马士提夫獒犬", minKg: 54.4, maxKg: 104.3, tier: SizeTier.giant),
  BreedSizeEntry(en: "Newfoundland", zh: "纽芬兰犬", minKg: 45.4, maxKg: 68.0, tier: SizeTier.giant),
  BreedSizeEntry(en: "Bernese Mountain Dog", zh: "伯恩山犬", minKg: 29.5, maxKg: 54.4, tier: SizeTier.giant),
  BreedSizeEntry(en: "Siberian Husky", zh: "西伯利亚雪橇犬（哈士奇）", minKg: 15.9, maxKg: 27.2, tier: SizeTier.medium),
  BreedSizeEntry(en: "Alaskan Malamute", zh: "阿拉斯加雪橇犬", minKg: 34.0, maxKg: 38.6, tier: SizeTier.large),
  BreedSizeEntry(en: "Samoyed", zh: "萨摩耶犬", minKg: 15.9, maxKg: 29.5, tier: SizeTier.medium),
  BreedSizeEntry(en: "Akita", zh: "秋田犬（美系）", minKg: 31.8, maxKg: 59.0, tier: SizeTier.giant),
  BreedSizeEntry(en: "Great Pyrenees", zh: "大白熊犬", minKg: 38.6, maxKg: 45.4, tier: SizeTier.giant),
  BreedSizeEntry(en: "Cane Corso", zh: "卡斯罗犬", minKg: 45.4, maxKg: 54.4, tier: SizeTier.giant),
  BreedSizeEntry(en: "Leonberger", zh: "兰波格犬", minKg: 54.4, maxKg: 77.1, tier: SizeTier.giant),
  BreedSizeEntry(en: "Anatolian Shepherd Dog", zh: "安纳托利亚牧羊犬", minKg: 36.3, maxKg: 68.0, tier: SizeTier.giant),
  BreedSizeEntry(en: "Miniature Schnauzer", zh: "迷你雪纳瑞", minKg: 4.5, maxKg: 9.1, tier: SizeTier.small),
  BreedSizeEntry(en: "Scottish Terrier", zh: "苏格兰梗", minKg: 8.2, maxKg: 10.0, tier: SizeTier.small),
  BreedSizeEntry(en: "West Highland White Terrier", zh: "西高地白梗", minKg: 6.8, maxKg: 9.1, tier: SizeTier.small),
  BreedSizeEntry(en: "Bull Terrier", zh: "牛头梗", minKg: 22.7, maxKg: 31.8, tier: SizeTier.large),
  BreedSizeEntry(en: "Parson Russell Terrier", zh: "帕尔森罗素梗", minKg: 5.9, maxKg: 7.7, tier: SizeTier.small),
  BreedSizeEntry(en: "Airedale Terrier", zh: "万能梗", minKg: 18.1, maxKg: 27.2, tier: SizeTier.medium),
  BreedSizeEntry(en: "Border Terrier", zh: "边境梗", minKg: 5.2, maxKg: 7.0, tier: SizeTier.small),
  BreedSizeEntry(en: "Staffordshire Bull Terrier", zh: "斯塔福郡斗牛梗", minKg: 10.9, maxKg: 17.2, tier: SizeTier.medium),
  BreedSizeEntry(en: "American Staffordshire Terrier", zh: "美国斯塔福郡梗", minKg: 18.1, maxKg: 31.8, tier: SizeTier.medium),
  BreedSizeEntry(en: "Soft Coated Wheaten Terrier", zh: "软毛麦色梗", minKg: 13.6, maxKg: 18.1, tier: SizeTier.medium),
  BreedSizeEntry(en: "Chihuahua", zh: "吉娃娃", minKg: null, maxKg: 2.7, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Pomeranian", zh: "博美犬", minKg: 1.4, maxKg: 3.2, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Maltese", zh: "马尔济斯犬", minKg: 1.8, maxKg: 3.2, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Yorkshire Terrier", zh: "约克夏梗", minKg: null, maxKg: 3.2, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Shih Tzu", zh: "西施犬", minKg: 4.1, maxKg: 7.3, tier: SizeTier.small),
  BreedSizeEntry(en: "Pug", zh: "巴哥犬", minKg: 6.4, maxKg: 8.2, tier: SizeTier.small),
  BreedSizeEntry(en: "French Bulldog", zh: "法国斗牛犬", minKg: 9.1, maxKg: 12.7, tier: SizeTier.medium),
  BreedSizeEntry(en: "Pekingese", zh: "北京犬（京巴）", minKg: 3.6, maxKg: 6.4, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Papillon", zh: "蝴蝶犬", minKg: 1.4, maxKg: 5.4, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Cavalier King Charles Spaniel", zh: "骑士查理王小猎犬", minKg: 5.9, maxKg: 8.2, tier: SizeTier.small),
  BreedSizeEntry(en: "Havanese", zh: "哈瓦那犬", minKg: 3.2, maxKg: 5.9, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Bichon Frise", zh: "比熊犬", minKg: 5.4, maxKg: 8.2, tier: SizeTier.small),
  BreedSizeEntry(en: "Chinese Crested", zh: "中国冠毛犬", minKg: 3.6, maxKg: 5.9, tier: SizeTier.tiny),
  BreedSizeEntry(en: "German Shepherd", zh: "德国牧羊犬", minKg: 22.7, maxKg: 40.8, tier: SizeTier.large),
  BreedSizeEntry(en: "Border Collie", zh: "边境牧羊犬", minKg: 13.6, maxKg: 20.4, tier: SizeTier.medium),
  BreedSizeEntry(en: "Pembroke Welsh Corgi", zh: "彭布罗克威尔士柯基犬", minKg: 11.3, maxKg: 13.6, tier: SizeTier.medium),
  BreedSizeEntry(en: "Cardigan Welsh Corgi", zh: "卡迪根威尔士柯基犬", minKg: 11.3, maxKg: 17.2, tier: SizeTier.medium),
  BreedSizeEntry(en: "Australian Shepherd", zh: "澳大利亚牧羊犬", minKg: 18.1, maxKg: 29.5, tier: SizeTier.medium),
  BreedSizeEntry(en: "Shetland Sheepdog", zh: "喜乐蒂牧羊犬", minKg: 6.8, maxKg: 11.3, tier: SizeTier.small),
  BreedSizeEntry(en: "Collie", zh: "苏格兰牧羊犬（粗毛柯利）", minKg: 22.7, maxKg: 34.0, tier: SizeTier.large),
  BreedSizeEntry(en: "Belgian Malinois", zh: "比利时马林诺斯犬", minKg: 18.1, maxKg: 36.3, tier: SizeTier.large),
  BreedSizeEntry(en: "Standard Poodle", zh: "标准贵宾犬", minKg: 18.1, maxKg: 31.8, tier: SizeTier.medium),
  BreedSizeEntry(en: "Miniature Poodle", zh: "迷你贵宾犬", minKg: 4.5, maxKg: 6.8, tier: SizeTier.small),
  BreedSizeEntry(en: "Toy Poodle", zh: "玩具贵宾犬（泰迪体型）", minKg: 1.8, maxKg: 2.7, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Bulldog", zh: "英国斗牛犬", minKg: 18.1, maxKg: 22.7, tier: SizeTier.medium),
  BreedSizeEntry(en: "Boston Terrier", zh: "波士顿梗", minKg: 5.4, maxKg: 11.3, tier: SizeTier.small),
  BreedSizeEntry(en: "Chow Chow", zh: "松狮犬", minKg: 20.4, maxKg: 31.8, tier: SizeTier.large),
  BreedSizeEntry(en: "Dalmatian", zh: "大麦町犬（斑点犬）", minKg: 20.4, maxKg: 31.8, tier: SizeTier.large),
  BreedSizeEntry(en: "Lhasa Apso", zh: "拉萨犬", minKg: 5.4, maxKg: 8.2, tier: SizeTier.small),
  BreedSizeEntry(en: "Shiba Inu", zh: "柴犬", minKg: 7.7, maxKg: 10.4, tier: SizeTier.small),
];

const List<BreedSizeEntry> kCatBreedSizeTiers = <BreedSizeEntry>[
  BreedSizeEntry(en: "Maine Coon", zh: "缅因猫", minKg: 4.5, maxKg: 11.3, tier: SizeTier.small),
  BreedSizeEntry(en: "Ragdoll", zh: "布偶猫", minKg: 4.5, maxKg: 9.1, tier: SizeTier.small),
  BreedSizeEntry(en: "British Shorthair", zh: "英国短毛猫", minKg: 3.2, maxKg: 7.7, tier: SizeTier.small),
  BreedSizeEntry(en: "American Shorthair", zh: "美国短毛猫", minKg: 2.7, maxKg: 6.8, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Siamese", zh: "暹罗猫", minKg: 2.7, maxKg: 4.5, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Bengal", zh: "孟加拉豹猫", minKg: 3.6, maxKg: 6.8, tier: SizeTier.small),
  BreedSizeEntry(en: "Norwegian Forest Cat", zh: "挪威森林猫", minKg: 3.6, maxKg: 8.6, tier: SizeTier.small),
  BreedSizeEntry(en: "Siberian", zh: "西伯利亚猫", minKg: 3.6, maxKg: 8.2, tier: SizeTier.small),
  BreedSizeEntry(en: "Scottish Fold", zh: "苏格兰折耳猫", minKg: 3.6, maxKg: 5.9, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Sphynx", zh: "斯芬克斯猫（无毛猫）", minKg: 2.7, maxKg: 6.4, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Munchkin", zh: "曼基康猫（短腿猫）", minKg: 2.7, maxKg: 4.1, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Turkish Angora", zh: "土耳其安哥拉猫", minKg: 3.6, maxKg: 6.8, tier: SizeTier.small),
  BreedSizeEntry(en: "Turkish Van", zh: "土耳其梵猫", minKg: 3.2, maxKg: 9.1, tier: SizeTier.small),
  BreedSizeEntry(en: "American Curl", zh: "美国卷耳猫", minKg: 2.3, maxKg: 4.5, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Selkirk Rex", zh: "塞尔凯克卷毛猫", minKg: 2.7, maxKg: 7.3, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Tonkinese", zh: "东奇尼猫", minKg: 3.2, maxKg: 5.4, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Japanese Bobtail", zh: "日本短尾猫", minKg: 2.3, maxKg: 4.5, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Ragamuffin", zh: "拉格玛芬猫", minKg: 4.5, maxKg: 9.1, tier: SizeTier.small),
  BreedSizeEntry(en: "Russian Blue", zh: "俄罗斯蓝猫", minKg: 2.3, maxKg: 5.4, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Birman", zh: "伯曼猫", minKg: 3.2, maxKg: 5.4, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Persian", zh: "波斯猫", minKg: 3.2, maxKg: 5.9, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Exotic Shorthair", zh: "异国短毛猫（加菲猫）", minKg: 4.5, maxKg: 5.4, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Burmese", zh: "缅甸猫", minKg: 3.6, maxKg: 6.8, tier: SizeTier.small),
  BreedSizeEntry(en: "Abyssinian", zh: "阿比西尼亚猫", minKg: 3.6, maxKg: 5.4, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Somali", zh: "索马里猫", minKg: 2.7, maxKg: 4.5, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Devon Rex", zh: "德文卷毛猫", minKg: 2.7, maxKg: 4.1, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Snowshoe", zh: "雪鞋猫", minKg: 3.2, maxKg: 6.4, tier: SizeTier.tiny),
  BreedSizeEntry(en: "Manx", zh: "马恩岛猫", minKg: 3.6, maxKg: 5.4, tier: SizeTier.tiny),
];

