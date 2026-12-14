/// 品种清单：按物种分组，够点到为止，不求穷举。
///
/// 为什么要有这份清单：上一轮把输入框改成下拉时用 sed 改坏了文件（删掉了
/// `if (p != null) {` 导致 112 个 analyze 错），只好回退成自由输入。但用户
/// 抱怨"品种要手打"是对的——大部分人只会打「英短」，打不出「英国短毛猫」，
/// 同一个品种在库里就会变成七八种写法，将来做品种相关的健康提示（比如
/// 缅因猫的 HCM、法斗的呼吸问题）根本对不上。
///
/// 所以这里的策略是：**给常见清单 + 留「其他」出口**。清单里没有的照样能手填，
/// 不因为我们要做分类而挡住用户。
library;

/// 物种 → 品种清单。顺序按国内实际饲养量排，不按拼音。
const Map<String, List<String>> kBreedsBySpecies = <String, List<String>>{
  'cat': <String>[
    '中华田园猫',
    '英国短毛猫',
    '美国短毛猫',
    '布偶猫',
    '暹罗猫',
    '橘猫',
    '狸花猫',
    '加菲猫（异国短毛）',
    '缅因猫',
    '波斯猫',
    '金吉拉',
    '银渐层',
    '金渐层',
    '起司猫',
    '折耳猫',
    '无毛猫（斯芬克斯）',
    '德文卷毛猫',
    '阿比西尼亚猫',
    '挪威森林猫',
    '豹猫（孟加拉）',
  ],
  'dog': <String>[
    '中华田园犬',
    '泰迪（贵宾）',
    '比熊',
    '金毛寻回犬',
    '拉布拉多',
    '柯基',
    '哈士奇',
    '阿拉斯加',
    '萨摩耶',
    '边牧',
    '柴犬',
    '博美',
    '雪纳瑞',
    '吉娃娃',
    '巴哥',
    '法斗',
    '英斗',
    '腊肠',
    '约克夏',
    '马尔济斯',
    '杜宾',
    '罗威纳',
    '德国牧羊犬',
    '秋田',
  ],
  'bird': <String>[
    '虎皮鹦鹉',
    '玄凤鹦鹉',
    '牡丹鹦鹉',
    '和尚鹦鹉',
    '太阳锥尾鹦鹉',
    '灰鹦鹉',
    '金刚鹦鹉',
    '文鸟',
    '十姐妹',
    '金丝雀',
    '八哥',
    '鹩哥',
    '画眉',
  ],
  'rabbit': <String>[
    '垂耳兔',
    '侏儒兔',
    '狮子头兔',
    '安哥拉兔',
    '新西兰白兔',
    '比利时兔',
    '中华白兔',
  ],
  'rodent': <String>[
    '仓鼠（金丝熊）',
    '仓鼠（三线）',
    '豚鼠（荷兰猪）',
    '龙猫（毛丝鼠）',
    '花枝鼠',
    '沙鼠',
    '刺猬',
  ],
  'reptile': <String>[
    '巴西龟',
    '中华草龟',
    '鳄龟',
    '陆龟（苏卡达）',
    '豹纹守宫',
    '鬃狮蜥',
    '绿鬣蜥',
    '玉米蛇',
    '球蟒',
    '王蛇',
  ],
  'fish': <String>[
    '金鱼',
    '锦鲤',
    '孔雀鱼',
    '斗鱼',
    '七彩神仙',
    '灯鱼',
    '斑马鱼',
    '鼠鱼',
    '龙鱼',
    '慈鲷',
  ],
  'other': <String>[
    '宠物猪',
    '羊驼',
    '雪貂',
    '蜜袋鼯',
    '蜘蛛',
    '蝎子',
    '蚂蚁',
  ],
};

/// 取某物种的清单；未知物种返回空列表（调用方据此只显示自由输入）。
List<String> breedOptionsFor(String species) =>
    kBreedsBySpecies[species] ?? const <String>[];

/// 把库里已存的品种映射到清单里的对应项。
///
/// 判定顺序（先严后松，避免"银渐层"被"英国短毛猫"抢走）：
///  1. 完全相等 → 就是它；
///  2. 存量字符串**包含**清单项（用户可能填了"英国短毛猫（银渐层）"）→ 取最长的那个；
///  3. 清单项包含存量字符串（用户填了"英短"这种简写）→ 取最短的那个。
/// 都对不上就返回 null，让调用方走「其他」+ 原值填进输入框。
///
/// 为什么按长度而不是按顺序：清单里「英国短毛猫」排在「银渐层」前面，按顺序
/// 会把银渐层归成英短，虽然血统上没错，但用户看到的会变，属于我们擅自改数据。
String? matchBreed(String species, String? raw) {
  final String? value = raw?.trim();
  if (value == null || value.isEmpty) {
    return null;
  }
  final List<String> options = breedOptionsFor(species);
  for (final String o in options) {
    if (o == value) {
      return o;
    }
  }
  String? bestContains;
  for (final String o in options) {
    if (value.contains(o) && (bestContains == null || o.length > bestContains.length)) {
      bestContains = o;
    }
  }
  if (bestContains != null) {
    return bestContains;
  }
  String? bestContained;
  for (final String o in options) {
    if (value.length >= 2 && o.contains(value) &&
        (bestContained == null || o.length < bestContained.length)) {
      bestContained = o;
    }
  }
  return bestContained;
}
