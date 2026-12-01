import '../../../core/engagement/easter_egg_catalog.dart';
import '../../../core/saved_projects/saved_project.dart';
import '../../../infrastructure/saved_projects/local_dance_note_store.dart';
import '../../../infrastructure/saved_projects/local_saved_project_store.dart';
import '../localization/app_text.dart';
import 'package:terpsichore/infrastructure/engagement/easter_egg_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:saver_gallery/saver_gallery.dart';
import 'package:terpsichore/infrastructure/engagement/emotion_backmail_service.dart';
import 'notification_settings_screen.dart';
import 'dance_notes_screen.dart';
import 'support_author_screen.dart';
import '../widgets/privacy_policy_tile.dart';

final class HomeScreen extends StatefulWidget {
  const HomeScreen({
    required this.onOpenFeature,
    this.active = true,
    super.key,
  });

  final ValueChanged<int> onOpenFeature;
  final bool active;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

final class _HomeScreenState extends State<HomeScreen> {
  late Future<int> _noteCount = _countNotes();
  late Future<int> _practiceCount = _countPracticeProjects();

  Future<int> _countNotes() async =>
      (await const LocalDanceNoteStore().load()).length;

  Future<int> _countPracticeProjects() async {
    final projects = await LocalSavedProjectStore.instance.list();
    return projects
        .where(
          (project) =>
              project.mode == SavedProjectMode.learning ||
              project.mode == SavedProjectMode.musicPractice,
        )
        .length;
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active && widget.active) {
      _noteCount = _countNotes();
      _practiceCount = _countPracticeProjects();
    }
  }

  Future<void> _openNotes() async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const DanceNotesScreen()));
    if (mounted) setState(() => _noteCount = _countNotes());
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppLanguage>(
    valueListenable: EmotionBackmailService.language,
    builder: (context, _, _) => SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final landscape = constraints.maxWidth > constraints.maxHeight;
          final cover = _BrandCover(compact: landscape);
          final features = _FeatureMenu(
            onOpenFeature: widget.onOpenFeature,
            onOpenNotes: _openNotes,
            noteCount: _noteCount,
            practiceCount: _practiceCount,
          );
          return DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xff111b2a), Color(0xff0f0d14)],
              ),
            ),
            child: landscape
                ? Row(
                    children: [
                      Expanded(child: cover),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(8, 16, 18, 16),
                          child: features,
                        ),
                      ),
                    ],
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
                    child: Column(
                      children: [cover, const SizedBox(height: 18), features],
                    ),
                  ),
          );
        },
      ),
    ),
  );
}

final class _BrandCover extends StatelessWidget {
  const _BrandCover({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.all(compact ? 18 : 0),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: compact ? 380 : 410),
          child: AspectRatio(
            aspectRatio: 1,
            child: Card(
              elevation: 12,
              shadowColor: const Color(0xffd6ad68).withValues(alpha: 0.28),
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
                side: BorderSide(
                  color: const Color(0xffd6ad68).withValues(alpha: 0.55),
                ),
              ),
              child: ColoredBox(
                color: const Color(0xfffffbf5),
                child: ValueListenableBuilder<int?>(
                  valueListenable: EmotionBackmailService.onlineStreak,
                  builder: (context, days, _) => GestureDetector(
                    onTap: () => EasterEggService.instance.count(
                      'logo',
                      10,
                      rapid: true,
                    ),
                    onLongPress: (days ?? 0) < 100
                        ? null
                        : () async {
                            EasterEggService.instance.engine.trigger('secret');
                            final save = await showDialog<bool>(
                              context: context,
                              builder: (context) => AlertDialog(
                                content: Text(
                                  (EmotionBackmailService.language.value ==
                                              AppLanguage.english
                                          ? easterEggsEnglish
                                          : easterEggs)['secret']!
                                      .message,
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(context, false),
                                    child: Text(appText(context, '關閉')),
                                  ),
                                  FilledButton(
                                    onPressed: () =>
                                        Navigator.pop(context, true),
                                    child: Text(appText(context, '儲存紀念圖')),
                                  ),
                                ],
                              ),
                            );
                            if (save != true) return;
                            try {
                              final data = await rootBundle.load(
                                'asset/logo2.png',
                              );
                              final result = await SaverGallery.saveImage(
                                data.buffer.asUint8List(
                                  data.offsetInBytes,
                                  data.lengthInBytes,
                                ),
                                fileName: 'Terpsichore-100-days.png',
                                skipIfExists: false,
                              );
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    result.isSuccess
                                        ? appText(context, '百日紀念圖已儲存')
                                        : appText(context, '儲存失敗，請確認相簿權限'),
                                  ),
                                ),
                              );
                            } catch (_) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(appText(context, '無法儲存百日紀念圖')),
                                ),
                              );
                            }
                          },
                    child: Image.asset(
                      (days ?? 0) >= 100 ? 'asset/logo2.png' : 'asset/logo.png',
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (!compact) ...[
          const SizedBox(height: 12),
          Text(
            'Dance · Learn · Grow',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: const Color(0xffe2c18a),
              letterSpacing: 2.4,
            ),
          ),
        ],
      ],
    ),
  );
}

final class _FeatureMenu extends StatelessWidget {
  const _FeatureMenu({
    required this.onOpenFeature,
    required this.onOpenNotes,
    required this.noteCount,
    required this.practiceCount,
  });

  final ValueChanged<int> onOpenFeature;
  final VoidCallback onOpenNotes;
  final Future<int> noteCount;
  final Future<int> practiceCount;

  @override
  Widget build(BuildContext context) {
    final english =
        EmotionBackmailService.language.value == AppLanguage.english;
    final sectionTitleStyle = Theme.of(context).textTheme.headlineSmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _LoginStreakCard(),
        const SizedBox(height: 24),
        Text(english ? 'Overview' : '總覽', style: sectionTitleStyle),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _OverviewCount(
                label: english ? 'Notes' : '筆記',
                count: noteCount,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Tooltip(
                message: english
                    ? 'Saved video learning and music practice projects'
                    : '已儲存的影片學習與純音樂練習專案',
                child: _OverviewCount(
                  label: english ? 'Practice records' : '練習記錄',
                  count: practiceCount,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Text(english ? 'Notes' : '紀錄筆記', style: sectionTitleStyle),
        const SizedBox(height: 10),
        _FeatureCard(
          icon: Icons.edit_note,
          accent: const Color(0xffe2c18a),
          title: english ? 'Dance notes' : '舞者筆記',
          description: english
              ? 'Keep practice notes alongside local videos'
              : '搭配本機影片記錄練舞重點',
          actionLabel: english ? 'Open notes' : '開啟筆記',
          onTap: onOpenNotes,
        ),
        const SizedBox(height: 24),
        Text(english ? 'Practice modes' : '練習方式', style: sectionTitleStyle),
        const SizedBox(height: 10),
        _FeatureCard(
          icon: Icons.school_outlined,
          accent: const Color(0xffc69cff),
          title: english ? 'Video learning' : '影片學習',
          description: english
              ? 'Video, selfie camera, eight-count alignment, loops and recording'
              : '影片、自拍鏡頭、八拍校正、片段循環與錄影',
          actionLabel: english ? 'Start dance practice' : '開始舞蹈練習',
          onTap: () => onOpenFeature(1),
        ),
        const SizedBox(height: 10),
        _FeatureCard(
          icon: Icons.compare_outlined,
          accent: const Color(0xff77c8ff),
          title: english ? 'A+B analysis' : 'A+B分析',
          description: english
              ? 'Compare two videos side by side and align speed and timing'
              : '並排比較兩支影片，校準速度、時間軸與輸出',
          actionLabel: english ? 'Compare videos' : '比較兩支影片',
          onTap: () => onOpenFeature(2),
        ),
        const SizedBox(height: 10),
        _FeatureCard(
          icon: Icons.graphic_eq,
          accent: const Color(0xffffc879),
          title: english ? 'Music practice' : '純音樂練習',
          description: english
              ? 'Original audio or AI six-stem separation with custom loops'
              : '原聲或 AI 六軌分離，自選聲部循環練習',
          actionLabel: english ? 'Choose practice music' : '選擇練習音樂',
          onTap: () => onOpenFeature(3),
        ),
        const SizedBox(height: 24),
        Text(english ? 'Tools' : '小工具', style: sectionTitleStyle),
        const SizedBox(height: 10),
        _FeatureCard(
          icon: Icons.movie_edit,
          accent: const Color(0xffffba75),
          title: english ? 'Video editor' : '影片剪輯',
          description: english
              ? 'Trim video, mix audio tracks and align a soundtrack to dance footage'
              : '影片裁切、多音軌混音，將原聲帶對齊舞蹈影片',
          actionLabel: english ? 'Start editing' : '開始剪輯影片',
          onTap: () => onOpenFeature(6),
        ),
        const SizedBox(height: 10),
        _FeatureCard(
          icon: Icons.video_settings_outlined,
          accent: const Color(0xff65dbc4),
          title: english ? 'Video converter' : '影片轉檔',
          description: english
              ? 'Detect MOV, MP4 and other inputs and choose an output format'
              : '自動偵測 MOV、MP4 等輸入格式，自選輸出格式',
          actionLabel: english ? 'Choose and convert a video' : '選擇影片並轉檔',
          onTap: () => onOpenFeature(4),
        ),
        const SizedBox(height: 10),
        _FeatureCard(
          icon: Icons.download_outlined,
          accent: const Color(0xffff9eb7),
          title: english ? 'Platform video download' : '平台影片下載',
          description: english
              ? 'Paste YouTube, Instagram, Facebook or Threads links and choose video quality'
              : '貼上 YouTube、IG、FB、Threads 連結，自選畫質下載',
          actionLabel: english ? 'Paste a video link' : '貼上影片連結',
          onTap: () => onOpenFeature(5),
        ),
        const SizedBox(height: 24),
        Card(
          child: ListTile(
            leading: const Icon(Icons.favorite_outline),
            title: Text(english ? 'Support the creator' : '支持作者'),
            subtitle: Text(
              english
                  ? 'Help keep Terpsichore dancing'
                  : '支持 Terpsichore 的開發與維護',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const SupportAuthorScreen(),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: Text(english ? 'Notifications & language' : '通知與語言設定'),
            subtitle: Text(
              english ? '繁體中文 / English' : 'Notifications & language',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const NotificationSettingsScreen(),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        PrivacyPolicyTile(english: english),
      ],
    );
  }
}

final class _OverviewCount extends StatelessWidget {
  const _OverviewCount({required this.label, required this.count});

  final String label;
  final Future<int> count;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 4),
          FutureBuilder<int>(
            future: count,
            builder: (context, snapshot) => Text(
              snapshot.hasError ? '—' : snapshot.data?.toString() ?? '…',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
        ],
      ),
    ),
  );
}

final class _LoginStreakCard extends StatelessWidget {
  const _LoginStreakCard();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppLanguage>(
    valueListenable: EmotionBackmailService.language,
    builder: (context, language, _) {
      final english = language == AppLanguage.english;
      return ValueListenableBuilder<int?>(
        valueListenable: EmotionBackmailService.onlineStreak,
        builder: (context, days, _) => ValueListenableBuilder<String?>(
          valueListenable: EmotionBackmailService.notificationMessage,
          builder: (context, message, _) => DecoratedBox(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xff33254c), Color(0xff22243d)],
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: const Color(0xffd6ad68).withValues(alpha: 0.5),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: [
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0x22f2c879),
                      shape: BoxShape.circle,
                    ),
                    child: SizedBox.square(
                      dimension: 46,
                      child: Icon(
                        Icons.local_fire_department_rounded,
                        color: Color(0xfff2c879),
                      ),
                    ),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          days == null
                              ? (english
                                    ? 'Loading login history…'
                                    : '正在讀取登入紀錄…')
                              : (english
                                    ? 'Current login streak: $days days'
                                    : '目前連續登入 $days 天'),
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                color: const Color(0xffffe3ad),
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                        const SizedBox(height: 2),
                        ValueListenableBuilder<int?>(
                          valueListenable:
                              EmotionBackmailService.bestOnlineStreak,
                          builder: (context, bestDays, _) => Text(
                            bestDays == null
                                ? (english
                                      ? 'Best login streak: —'
                                      : '最高連續登入 — 天')
                                : (english
                                      ? 'Best login streak: $bestDays days'
                                      : '最高連續登入 $bestDays 天'),
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: const Color(0xffffe3ad)),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          message ??
                              (english
                                  ? "Preparing today's message from Terpsichore…"
                                  : '正在準備 Terpsichore 的今日訊息…'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

final class _FeatureCard extends StatelessWidget {
  const _FeatureCard({
    required this.icon,
    required this.accent,
    required this.title,
    required this.description,
    required this.actionLabel,
    required this.onTap,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final String description;
  final String actionLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(16),
              ),
              child: SizedBox.square(
                dimension: 54,
                child: Icon(icon, color: accent, size: 30),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 3),
                  Text(
                    description,
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: Colors.white70),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    actionLabel,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios, size: 17, color: accent),
          ],
        ),
      ),
    ),
  );
}
