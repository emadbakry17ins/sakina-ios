# Pending app changes

تغييرات مسجّلة على تطبيق iOS ولم تُبنَ بعد. لا بناء ولا رفع لأي نسخة قبل إذن إماد.

---

## نسخة ١.٦ — نطاق التسميع (مع باقي الإصلاحات الأصلية)

### ١) التلاوة مش بترجع لوحدها بعد ما تطبيق تاني ياخد الصوت

**البلاغ** (١٢:٤٩ ص، ٣١ ديسمبر ٢٠٢٦): المستخدم شغّل تلاوة، فتح تيك توك، قفل تيك توك — التلاوة وقفت ومرجعتش لوحدها. لازم يرجع لسكينة ويدوس تشغيل بنفسه.

**السبب الجذري**
- مشغّل التلاوة في الصفحة بيتشغل جوه `WKWebView` (الصوت ملك الصفحة، و`SakinaState.nativeActive == false`).
- المراقب الموجود لـ`AVAudioSession.interruptionNotification` في `Shared/SakinaShared.swift` (دالة `configureSessionObservers()`) بيعالج الاستئناف للمشغّل الأصلي بس:
  - عند `.began` بينادي `self.pause()` ويحطّ `resumeAfterInterruption = true`.
  - عند `.ended` مع `.shouldResume` بينادي `self.play()`.
- `play()` محكوم بـ`SakinaState.nativeActive` (سطر ١٠٨٧ تقريبًا). في حالة الصفحة `nativeActive = false`، فمفيش أي حاجة بتطلب من الصفحة ترجّع `<audio>`.
- كمان iOS بيوقف عنصر الميديا في الويب من غير ما يبعت حدث `pause` للجافاسكريبت في أغلب الحالات، فالصفحة فاكرة إنها لسه شغالة بينما الصوت واقف فعليًا.
- تطبيق زي تيك توك بياخد الـaudio session ويوقفها؛ لما يرجع، لازم `AVAudioSession.setActive(true)` تاني قبل الاستئناف وإلا `play()` هيفشل بصمت.

**الإصلاح المقترح**
1. في `configureSessionObservers()`، عند `.began`: لو `!SakinaState.nativeActive && SakinaState.isPlaying` نحطّ علامة جديدة `webWasPlaying = true` (منفصلة عن `resumeAfterInterruption` الخاصة بالمشغّل الأصلي).
2. عند `.ended`: لو `webWasPlaying` و`.shouldResume`:
   - `try? AVAudioSession.sharedInstance().setActive(true)`
   - نطلب من الصفحة ترجّع التشغيل: دالة جسر جديدة `__sakinaResumeAudio` تُحقن في الصفحة عبر `callOfficialPage`/`callPageFunction` (نفس طريقة `__sakinaNativeState`)، ووظيفتها: تختار عنصر الصوت الشغّال (`document.querySelectorAll('audio')`)، تنادي `el.play()`، وتحدّث حالة الواجهة لو نجحت.
   - نرجّع `webWasPlaying = false` بعد المحاولة، وأي وقفة يدوية من المستخدم تمسحها.
3. نضيف نفس المعالجة لـ`AVAudioSession.mediaServicesWereResetNotification` (بتحصل بعد مكالمات طويلة): إعادة تفعيل الجلسة + استئناف لو كان شغّال.
4. في `routeChange` الحالي: `oldDeviceUnavailable` بيعمل `pause()` — ده صح للسماعات، بس لازم نتأكد إنه مش بيمسح `webWasPlaying` وهو مش المفروض.

**الملفات المتأثرة**
- `Shared/SakinaShared.swift` — `configureSessionObservers()`، وأي مسار بيبعت حالة التشغيل للصفحة.
- `Sakina/SakinaApp.swift` — حقن `__sakinaResumeAudio` في الـuser script.
- الصفحة نفسها (سكينة اللايف) — لو محتاجة دالة `window.__sakinaResumeAudio` تستقبل الطلب.

**اختبار مقترح على جهاز حقيقي** (مش محاكي — المحاكي مش بيحاكي الـinterruption صح)
1. شغّل تلاوة من صفحة المصحف وسيبها ٢٠–٣٠ ثانية.
2. افتح تيك توك (أو يوتيوب) وشغّل فيديو صوتي، سيب الصوت يشتغل ١٠ ثواني.
3. اقفل التطبيق التاني وارجع لسكينة من غير ما تلمس أي زر.
4. المتوقع: التلاوة ترجع من نفس الموضع تلقائيًا، وأزرار التحكم (شاشة القفل ومركز التحكم) تفضل متزامنة.
5. حالات إضافية: مكالمة داخلة وقطعها؛ سحب سماعات البلوتوث أثناء التشغيل (المتوقع هنا: توقف، مش استئناف)؛ تشغيل تلاوة من الودجت وبعدها نفس الاختبار.

**الحالة**: مسجّل في نطاق ١.٦. لم يُبنَ. البناء يحتاج إذن إماد.
