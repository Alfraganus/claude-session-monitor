/// Interfeysga beriladigan tayyor ma'lumot.
/// Tartibi ro'yxatdagi tartib bilan bir xil.
enum SessionState {
  /// Foydalanuvchi javobini kutyapti.
  waiting,

  /// Hozir ishlayapti.
  busy,

  /// Ish javobsiz yoki yarim yo'lda to'xtagan.
  unfinished,

  /// Claude javob berib bo'lgan. Ish tugaganini faqat foydalanuvchi biladi.
  answered,

  /// Foydalanuvchi yakunlangan deb belgilagan.
  done,
}

enum StepStatus { pending, inProgress, completed }

class Prompt {
  const Prompt(this.text, this.at);
  final String text;
  final int at;
}

class PlanStep {
  const PlanStep(this.text, this.status);
  final String text;
  final StepStatus status;

  PlanStep withStatus(StepStatus s) => PlanStep(text, s);
}

class Session {
  const Session({
    required this.id,
    required this.title,
    required this.cwd,
    required this.state,
    required this.open,
    required this.automated,
    required this.since,
    required this.prompts,
    this.reason,
    this.activity,
    this.plan,
    this.result,
    this.link,
    this.file,
  });

  final String id;
  final String title;
  final String cwd;
  final SessionState state;

  /// Jarayoni hozir ochiqmi.
  final bool open;

  /// `claude -p` yoki SDK orqali skript ishga tushirgan sessiya.
  final bool automated;
  final int since;
  final List<Prompt> prompts;
  final String? reason;
  final String? activity;
  final List<PlanStep>? plan;
  final String? result;

  /// Claude desktop ilovasidagi sessiya havolasi.
  final String? link;

  /// Suhbat yozuvi (jsonl).
  final String? file;

  Session asDone() => Session(
    id: id,
    title: title,
    cwd: cwd,
    state: SessionState.done,
    open: open,
    automated: automated,
    since: since,
    prompts: prompts,
    plan: plan,
    result: result,
    link: link,
    file: file,
  );

  String get project => baseName(cwd);

  /// "Ha", "davom et" kabi qisqa javob topshiriqni anglatmaydi: undan oldingi asl topshiriq olinadi.
  Prompt get task => prompts.lastWhere((p) => p.text.length >= 25, orElse: () => prompts.last);

  int get stepsDone => plan?.where((s) => s.status == StepStatus.completed).length ?? 0;

  PlanStep? get currentStep => plan?.where((s) => s.status == StepStatus.inProgress).firstOrNull;

  bool matches(String query) =>
      query.isEmpty ||
      title.toLowerCase().contains(query) ||
      project.toLowerCase().contains(query) ||
      prompts.any((p) => p.text.toLowerCase().contains(query));

  /// Ekranga ta'sir qiladigan maydonlar o'zgarganini bilish uchun.
  int get signature => Object.hash(
    id, title, cwd, state, open, since, reason, activity, result, link, prompts.length, prompts.last.at, //
    plan == null ? null : Object.hashAll(plan!.expand((s) => [s.text, s.status.index])),
  );
}

String baseName(Object? path) =>
    path is String ? path.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).lastOrNull ?? '' : '';
