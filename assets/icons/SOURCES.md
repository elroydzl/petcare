# 图标与角色资产来源及处理链

本工程共接入两套原版治愈水彩视觉资产（**全部由外部冻结母版库只读导出，工程内不改形、不降色阶、不做二次滤镜处理**）：

- `assets/icons/`：**60 张原版水彩图标 × 4 档 = 240 个文件**
- `assets/characters/`：**4 只原版全身萌宠角色插画 × 3 档 = 12 个文件**

## 一、母版来源

| 项 | 值 |
|---|---|
| 母版总包 | `F:\DSH工作区\Desgin\UI\Icon\asset-library-pack-2026-11-15\`（2026-11-15 冻结交付） |
| 核心水彩图标（38 张） | `<总包>/icons/v4-color-final/`（30 语义 + 8 基础 UI） |
| 扩展水彩图标（22 张） | `<总包>/icons/extension-v2-gecko-v1/`（6 异宠 + 9 物种水彩头像 + 7 扩展 UI，爬宠采用守宫 v1 版） |
| 全身萌宠角色（4 张） | `<总包>/characters/animal-characters-v1/`（犬 / 猫 / 鹦鹉 / 守宫） |
| 授权 | 本项目自制内部视觉资产，随项目发布 |

## 二、处理链（仅预乘 Alpha 高质量下采样一步）

```
母版原图  ──premul_bicubic_resize──►  各 DPR 档位 PNG
```

下采样全程在 **预乘 Alpha 色彩空间（`Format32bppPArgb` + `HighQualityBicubic`）** 完成，避免透明边缘混入黑底产生灰黑描边，完整保留原版水彩柔边与纸纹层次。

## 三、分辨率档位

### 1. 图标 `assets/icons/`（56dp 基准，60 张 × 4 档）

| 目录 | 尺寸 | 用途 |
|---|---|---|
| `./`（1.0x） | 56×56 | dpr 1.0 |
| `2.0x/` | 112×112 | dpr 2.0 |
| `3.0x/` | 168×168 | dpr 3.0（主流机型） |
| `4.0x/` | 224×224 | dpr 4.0 |

### 2. 全身角色 `assets/characters/`（180dp 基准，4 张 × 3 档）

| 目录 | 尺寸 | 用途 |
|---|---|---|
| `./`（1.0x） | 180×180 | dpr 1.0 |
| `2.0x/` | 360×360 | dpr 2.0 |
| `3.0x/` | 540×540 | dpr 3.0+（首页主视觉相框无实拍照回落、档案空态） |

`pubspec.yaml` 仅声明 `- assets/icons/` 与 `- assets/characters/`，由 Flutter 自动识别同级 `2.0x/3.0x/4.0x` 分辨率变体。

## 四、文件对应表（60 张图标 + 4 张角色）

### 1. 日常与健康护理（30 张）

| 工程名 | 母版原名 | 工程名 | 母版原名 |
|---|---|---|---|
| `daily.hydration` | `petcare_hydration.png` | `care.bath` | `petcare_bath.png` |
| `daily.feeding` | `petcare_feeding.png` | `care.toothbrushing` | `petcare_toothbrushing.png` |
| `daily.urination` | `petcare_urination.png` | `care.nails` | `petcare_nails.png` |
| `daily.defecation` | `petcare_defecation.png` | `care.grooming-brush` | `petcare_grooming_brush.png` |
| `daily.walk` | `petcare_walk.png` | `care.grooming` | `petcare_grooming.png` |
| `daily.play` | `petcare_play.png` | `care.water-change` | `petcare_water_change.png` |
| `daily.sleep` | `petcare_sleep.png` | `care.bowl-wash` | `petcare_bowl_wash.png` |
| `health.medication` | `petcare_medication.png` | `care.litter-clean` | `petcare_litter_clean.png` |
| `health.vaccine` | `petcare_vaccine.png` | `supplies.purchase` | `petcare_purchase.png` |
| `health.deworming` | `petcare_deworming.png` | `system.profile` | `petcare_profile.png` |
| `health.weight` | `petcare_weight.png` | `system.plan` | `petcare_plan.png` |
| `health.respiration` | `petcare_respiration.png` | `system.reminder` | `petcare_reminder.png` |
| `health.heart-rate` | `petcare_heart_rate.png` | `system.stats` | `petcare_stats.png` |
| `health.symptom` | `petcare_symptom.png` | `health.visit` | `petcare_visit.png` |
| `health.checkup` | `petcare_checkup.png` | `health.treatment` | `petcare_treatment.png` |

### 2. 异宠专属指标（6 张，已全量补齐）

| 工程名 | 母版原名 | 对应指标 |
|---|---|---|
| `exotic.feather` | `petcare_feather.png` | `feather`（羽毛状态） |
| `exotic.uvb` | `petcare_uvb.png` | `uvb`（UVB 晒灯） |
| `exotic.hay` | `petcare_hay.png` | `hay`（干草摄入） |
| `exotic.shedding` | `petcare_shedding.png` | `shedding`（蜕皮） |
| `exotic.teeth` | `petcare_teeth.png` | `teeth`（牙齿检查 / 磨牙） |
| `exotic.humidity` | `petcare_humidity.png` | `humidity`（温湿度） |

### 3. 物种水彩头像（9 张）与全身角色（4 张）

| 工程名 | 母版原名 | 用途 |
|---|---|---|
| `animal.dog` / `animal.cat` / `animal.bird` / `animal.rabbit` / `animal.hamster` / `animal.lizard` / `animal.turtle` / `animal.chicken` / `animal.duck` | `petcare_<species>.png` | `PetAvatar` 无实拍照时的原版水彩头像回落（替代系统 Emoji） |
| `char.dog` / `char.cat` / `char.parrot` / `char.lizard` | `char_<name>.png` | 首页 `_PetHeroCard` 无实拍照主视觉插画、空态引导插画 |

### 4. 界面操作图标（15 张）

- 基础 8 张：`ui.today`、`ui.calendar`、`ui.settings`、`ui.add`、`ui.add-pencil`、`ui.edit`、`ui.delete`、`ui.minus`
- 扩展 7 张：`ui.album`、`ui.back`、`ui.camera`、`ui.expand`、`ui.filter`、`ui.more`、`ui.save`
