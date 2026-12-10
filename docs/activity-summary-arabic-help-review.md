# Activity Summary Arabic contextual help review

Follow-up to the Activity & Coverage Summary refactor. Implementation and initial verification were completed locally; the user subsequently authorized a selective commit and push to `firebase-production`. No backend, permission, counting, snapshot, caching, or request-flow changes. No production access, data/schema change, migration, manual deployment, or APK build.

## Inventory and implementation

The starting page had no per-element Arabic contextual help. Several customer fields shared one subtitle, so field-specific help needed separate layout elements. Existing secondary metrics and conditional states remain present. Status and days-since-visit now expose already-returned API fields; missing values are displayed as unavailable, never as zero or Active. Customer-card navigation uses the same permitted detail pages via an explicit action.

- Central copy and reusable `SummaryHelp` / `SummaryHelpButton`: 75 distinct help entries, reused at each relevant row or control instance.
- An 18-pixel outlined exclamation circle has a minimum 48-by-48 logical-pixel target, an Arabic semantic label, and normal keyboard focus/activation.
- Tap/click opens an RTL, scrollable dialog with Arabic title/body and an accessible close action. Dates/numbers and the adjacent displayed value use a separate LTR text block so bidirectional layout does not reorder them inside Arabic prose.
- Help owns no data-loading or page-state callbacks. Filters, tab/scroll controllers, request coalescing, stale-response protection, applied snapshots, and lazy server pagination are unchanged.
- Filter help is outside the dropdown/button hit target. Tabs and expansion titles retain their existing controls; tests verify that tapping their help does not activate them.
- Responsive customer fields wrap instead of using a fixed-height subtitle. Cards keep one label help icon for the label and number, as requested.

The inventory below covers every page-owned element, including conditional states, expanded sections, repeated activity/representative/customer fields, and disabled actions. Repeated dropdown options are explained by their adjacent filter help. The existing framework date-picker dialog and the help dialog itself retain their standard controls; this change does not recursively attach help to help controls or modify the shared framework calendar. Decorative spacing/icons have no separate entry.

## Semantic review

Copy was checked against `backend/crm/monthly_summary.py`: inclusive visit-date periods; raw non-draft reports; deduplication by type/customer/effective owner/date; distinct customer totals; current classification; Monday-Sunday weeks clipped to the selected period; current eligible roster with reassignment history; last report on/before the reference date; inclusive inactivity cutoff plus no-history customers. Only visited and unvisited partition the eligible roster. The inactivity/no-history categories overlap and must not be added. Operational status constrains roster coverage, not historical activity. The effective owner falls back to the linked customer's representative only if the report has no representative. Missing row values are described honestly.

## Validation

Actual results for this task (2026-12-10):

| Check | Actual result |
| --- | --- |
| `flutter test --no-pub test/monthly_summary_activity_test.dart test/activity_summary_help_component_test.dart --reporter expanded` | **20 passed, zero failures, exit 0**, completed in 22 seconds. Ten summary tests include the seven existing regressions plus inventory/interaction, keyboard/semantics, and copy-meaning tests. Ten component-matrix tests cover 750 dialog cases. The existing run was resumed after the interruption; no duplicate test run was started. |
| `flutter analyze --no-pub` | Exit 1: **six existing informational findings** in unrelated `main.dart` code (four brace-style and two async-context notices); no findings in the new component, summary page, or tests. |
| `git diff --check` | Passed; Git emitted existing LF/CRLF normalization warnings. No staging or commit was performed during that initial local-only phase. |
| `flutter test --platform chrome test/activity_summary_help_component_test.dart --reporter expanded` | **Not verified**: a real headless Chrome process launched on a local test URL, but the runner remained at suite loading with zero completed tests. The identified test process tree was stopped. This is not a passing browser test. |

These are widget-test results, not visual sign-off in a real browser or on physical mobile devices. No real-browser layout, interaction, or assistive-technology pass is claimed. Initial test iterations refined the inventory assertion to allow one help icon for a metric card label and number, and found an empty screen-reader label; the component now supplies an explicit Arabic semantic label and the keyboard/semantics regression passes.

Widget coverage includes all 75 entries on the actual summary page, every informational text leaf (with the explicit one-help-per-card allowance), conditional dates/sections/loading/error/empty states, two customer rows including missing and present values, repeated activity and representative fields, inactive tabs, disabled controls, and loaded/unloaded details. Every audited help interaction checks request count, page element identity, filter values, tab index, scroll offset, and expansion state. Separate copy assertions cover the important counting/ownership distinctions.

The component matrix opens all 75 Arabic dialogs at widths 320/375/390/430/1280 in both LTR and RTL at 2x text scaling (750 dialog cases). It checks reachable close controls, RTL content, no layout exceptions, and no adjacent button activation. The summary-page matrix also covers those widths/directions at 2x text. Keyboard tests cover Tab/Enter/Escape, focus return, Arabic semantics, and target size.

A direct comparison with the committed summary confirms that the entire request/loading method is unchanged. No Activity Summary test runner or process from the attempted Chrome test remains running.

No new API/query performance claim is made. The request regression checks verify zero additional requests from help, and the existing deferred-details and filter batching tests remain in place. No full performance benchmark or physical-device screen-reader session was run for this copy/UI-only task.

## Changed files

- `frontend/lib/features/activity_summary/activity_summary_help.dart`: reusable component and centralized Arabic copy.
- `frontend/lib/features/activity_summary/activity_summary_page.dart`: complete help wiring and per-field responsive presentation.
- `frontend/lib/main.dart`: one new import only for this task; pre-existing unrelated edits preserved.
- `frontend/test/monthly_summary_activity_test.dart`: page inventory, content, interaction and accessibility regressions, plus existing summary regressions.
- `frontend/test/activity_summary_help_component_test.dart`: all-copy layout/interaction matrix, independently runnable in Chrome.
- `docs/activity-summary-arabic-help-review.md`: review, verification evidence, and complete copy checklist.

## Selective release review

The release was reconstructed from base `6365c08e22706cf5fe458c500b5a59d75981b81a` plus only the six files listed above, in an isolated temporary copy. `frontend/lib/main.dart` was reconstructed from the committed base with exactly one added import for `activity_summary_help.dart`; none of its unrelated working-tree hunks are part of this change. The test package configuration was verified to resolve the isolated frontend itself.

The isolated release reran `flutter test --no-pub test/monthly_summary_activity_test.dart test/activity_summary_help_component_test.dart --reporter expanded`: **20 passed, zero failures, exit 0**, in 25 seconds. This verifies the proposed commit independently of unrelated working-tree changes. The previous browser-verification limitation remains; no new browser pass or clean analyzer result is claimed.

Release safeguards include an exact six-path staged allowlist, byte/content comparison of staged files against the reviewed release, `git diff --cached --check`, preservation hashes for all pre-existing modified/untracked working files (including the full mixed `main.dart`), a normal non-force push, and remote branch SHA comparison after pushing. No migration or backend file is included.

## Completed element-to-Arabic-text checklist

Each row is implemented; where an element repeats, its icon repeats beside each field/action rather than appearing once per row. The English element column identifies the exact scope of reuse. The Arabic text below is the literal centralized copy, not a paraphrase. Dialogs also show available adjacent values/context.

| Done / stable ID | Page element(s) | Arabic title | Arabic explanation |
| --- | --- | --- | --- |
| [x] `title` | Activity & Coverage Summary title | ملخص النشاط والتغطية | يعرض التقارير والزيارات المسجلة وتغطية العملاء ضمن صلاحياتك. أرقام النشاط تتبع مالك التقرير، بينما التغطية تتبع قائمة العملاء الحالية؛ لذلك قد تختلف أعداد العملاء بينهما. |
| [x] `back` | Back action (when the route can pop) | العودة | يعود إلى الشاشة السابقة. لا يطبّق اختيارات الفلاتر ولا يحدّث النتائج. |
| [x] `filters` | Date range and filters heading | الفترة والفلاتر | هذه اختيارات قيد الإعداد. تعديلها لا يغيّر الأرقام حتى تضغط عرض النتائج. وصف النتائج أسفلها يبيّن النطاق الذي تنتمي إليه الأرقام فعلاً. |
| [x] `range` | Range dropdown: Today / This week / Month / Custom dates | نوع الفترة | اختر اليوم، أو الأسبوع من الاثنين حتى اليوم، أو شهراً، أو تاريخين مخصصين. اليوم حسب تاريخ الخادم المحلي. الشهر الحالي ينتهي اليوم، والأشهر الأخرى تشمل الشهر كاملاً. الاختيار لا يطبّق إلا بعرض النتائج. |
| [x] `month` | Month dropdown (monthly range) | الشهر | رقم الشهر المراد عرضه مع السنة المختارة؛ مثلاً ١١ يعني نوفمبر. يؤثر في النشاط والتغطية بعد عرض النتائج فقط. |
| [x] `year` | Year dropdown (monthly range) | السنة | سنة الشهر المختار. لا تتغير النتائج المعروضة حتى تضغط عرض النتائج. |
| [x] `start_date` | Start date action (custom range) | بداية الفترة | يفتح التقويم لتحديد أول يوم مشمول في النشاط والتغطية. إذا تجاوز النهاية تُعدّل النهاية إلى اليوم نفسه. يلزم عرض النتائج لتطبيق الاختيار. |
| [x] `end_date` | End date action (custom range) | نهاية الفترة | يفتح التقويم لتحديد آخر يوم مشمول. إذا سبق البداية تُعدّل البداية إلى اليوم نفسه. يصبح هذا اليوم أيضاً التاريخ المرجعي للتغطية بعد عرض النتائج. |
| [x] `representative` | Representative dropdown | المندوب | اختر من المندوبين المسموح لك برؤيتهم فقط. الأسماء المتكررة تُميّز باسم المستخدم أو معلومات متاحة أخرى. بعد عرض النتائج، النشاط حسب مالك التقرير الفعلي، والتغطية حسب المندوب المعيّن للعميل حالياً. |
| [x] `governorate` | Governorate dropdown | المحافظة | يقيّد النطاق بالمحافظة المختارة بعد عرض النتائج: محافظة مندوب التقرير للنشاط، ومحافظة المندوب الحالي للعميل للتغطية. خيار الكل يبقى ضمن صلاحياتك. |
| [x] `customer_type` | Customer type dropdown | نوع العميل | اختر الأطباء أو الصيدليات أو كليهما. يؤثر في التقارير والزيارات والعملاء المؤهلين بعد عرض النتائج. |
| [x] `classification` | Current classification dropdown | التصنيف الحالي | الفلترة حسب تصنيف العميل الحالي، وليس بالضرورة تصنيفه وقت الزيارة. غير مصنف يشمل التصنيف الفارغ أو غير المحدد. يطبّق على النشاط والتغطية عند عرض النتائج. |
| [x] `operational_status` | Included customer status dropdown | حالة العملاء المشمولين | يحدد حالات العملاء في قائمة التغطية الحالية، مثل نشط أو مغلق. لا يستبعد التقارير التاريخية من أرقام النشاط. اختيار كل الحالات يبقى ضمن الصلاحيات. يلزم عرض النتائج للتطبيق. |
| [x] `pending` | Changed / matching requested-filter status messages | حالة اختيارات الفلاتر | وجود تعديلات يعني أنها لم تُرسل بعد. تطابق الاختيارات مع الطلب لا يعني نجاح تحميله؛ عند الانتظار أو الخطأ تبقى النتائج السابقة مرتبطة بوصف نطاقها الأصلي. |
| [x] `apply` | Show results action | عرض النتائج | يطبّق اختيارات الفلاتر ويحدّث النتائج بطلب واحد. تغيير الاختيارات وحده لا يحدّث الأرقام. أثناء الانتظار تبقى النتائج القديمة موسومة بأنها سابقة. |
| [x] `reset` | Reset filters action | إعادة ضبط الفلاتر | يعيد الاختيارات إلى الشهر الحالي وكل المندوبين والمحافظات والأنواع والتصنيفات المسموحة، والعملاء النشطين للتغطية. لا يطلب بيانات ولا يغيّر الأرقام حتى تضغط عرض النتائج. |
| [x] `refresh` | Refresh results action and pull-to-refresh gesture | تحديث النتائج | يعيد طلب آخر نطاق أُرسل مع إعدادات التغطية الحالية دون تطبيق التعديلات غير المرسلة. السحب للتحديث يفعل الشيء نفسه. بعد فشل طلب جديد، يحاول هذا الإجراء طلب ذلك النطاق مجدداً. |
| [x] `filter_note` | Reset / apply / refresh explanatory note | طريقة تطبيق الاختيارات | إعادة الضبط تغيّر الاختيارات فقط، وعرض النتائج يطبّقها، والتحديث يعيد آخر طلب. لذلك قد تختلف الاختيارات الحالية عن النطاق المكتوب فوق الأرقام. |
| [x] `loading` | Results-level progress indicator (initial load and refresh) | جارٍ تحميل النتائج | يوجد طلب قيد التنفيذ. تبقى الشاشة وموضع القراءة محفوظين، والنتائج المحتفظ بها تخص نطاقها السابق حتى ينجح الطلب. فتح المساعدة لا ينشئ طلباً إضافياً. |
| [x] `error` | Loading failure message, with or without retained results | تعذّر تحميل النتائج | لم تُستبدل النتائج بالطلب الذي فشل. إن وجدت أرقام سابقة فهي تخص النطاق المكتوب معها، وليست الاختيارات الجديدة. استخدم تحديث النتائج للمحاولة مجدداً. |
| [x] `results` | Displayed results / Previous results heading | حالة النتائج المعروضة | النتائج المعروضة تخص الفترة والوصف أسفل هذا العنوان. عبارة النتائج السابقة تعني أنها محتفظ بها أثناء تحديث أو بعد فشله؛ لا تنسبها إلى الاختيارات الجديدة. |
| [x] `applied_dates` | Actual applied date range | الفترة المطبقة فعلياً | التاريخان هما بداية ونهاية الفترة التي حُسبت لها الأرقام المعروضة، وكلا اليومين مشمول. قد يختلفان عن اختيار غير مطبّق أو طلب لم ينجح بعد. |
| [x] `scope` | Applied scope description, including roster status | نطاق النتائج المعروضة | يصف المندوب والمحافظة والنوع والتصنيف المطبقة على هذه النتائج. حالة العملاء تخص قائمة التغطية فقط. النشاط يتبع مالك التقرير التاريخي، والتغطية تتبع التعيين الحالي. لا يصف هذا السطر تعديلات لم تُحمّل بنجاح. |
| [x] `updated` | Updated timestamp (when supplied) | وقت إعداد النتائج | وقت إنشاء استجابة الخادم لهذه المجموعة من الأرقام والتفاصيل. ليس تاريخ آخر زيارة، ولا يعني وجود تحقق مستقل من زيارة فعلية. |
| [x] `reports` | Reports card label and number | التقارير | عدد التقارير المرسلة ضمن الفترة والفلاتر المطبقة. لا يشمل المسودات. يحتسب كل تقرير على حدة حتى عند وجود عدة تقارير للعميل نفسه في اليوم نفسه. |
| [x] `visits` | Visits card label and number | الزيارات المحتسبة | تقارير نفس نوع العميل ونفس العميل عند نفس المندوب المالك الفعلي وبنفس يوم الزيارة تُحسب زيارة واحدة. يلزم عميل واحد مرتبط ومالك قابل للتحديد. هذه زيارات مستنتجة من التقارير وليست إثباتاً مستقلاً لزيارة ميدانية. |
| [x] `doctors` | Doctors visited card label and number | الأطباء الذين تمت زيارتهم | عدد الأطباء المختلفين الذين لديهم زيارة محتسبة ضمن الفترة والفلاتر المطبقة؛ الطبيب يُحسب مرة واحدة مهما تكررت زياراته. يتبع نطاق النشاط، وليس بالضرورة قائمة العملاء الحالية. |
| [x] `pharmacies` | Pharmacies visited card label and number | الصيدليات التي تمت زيارتها | عدد الصيدليات المختلفة التي لديها زيارة محتسبة ضمن الفترة والفلاتر المطبقة؛ الصيدلية تُحسب مرة واحدة مهما تكررت زياراتها. يتبع نطاق النشاط، وليس بالضرورة قائمة العملاء الحالية. |
| [x] `distinct_note` | Distinct-customer explanation | العملاء المختلفون | أعداد الأطباء والصيدليات تستبعد تكرار العميل داخل كل نوع. عدد الزيارات قد يكون أكبر لأن العميل نفسه قد يُزار في أيام مختلفة أو بواسطة مندوبين مختلفين. |
| [x] `details` | More details expansion heading/action | تفاصيل إضافية | يفتح أو يطوي أرقاماً ثانوية وتفصيل النشاط حسب المندوب. يستخدم النتائج المحملة نفسها ولا يطلب بيانات جديدة. |
| [x] `drafts` | Draft reports secondary metric | المسودات | عدد تقارير المسودة الواقعة ضمن الفترة والفلاتر المطبقة. تعرض منفصلة ولا تدخل في التقارير المرسلة أو الزيارات المحتسبة. |
| [x] `doctor_reports` | Doctor reports secondary metric | تقارير الأطباء | عدد التقارير المرسلة المرتبطة بأطباء ضمن نطاق النشاط المعروض، دون دمج التقارير المتكررة. لا يشمل المسودات. |
| [x] `pharmacy_reports` | Pharmacy reports secondary metric | تقارير الصيدليات | عدد التقارير المرسلة المرتبطة بصيدليات ضمن نطاق النشاط المعروض، دون دمج التقارير المتكررة. لا يشمل المسودات. |
| [x] `doctor_visits` | Doctor visits secondary metric | زيارات الأطباء | عدد زيارات الأطباء بعد دمج تقارير الطبيب نفسه والمالك الفعلي نفسه وتاريخ الزيارة نفسه، ضمن نطاق النشاط المعروض. |
| [x] `pharmacy_visits` | Pharmacy visits secondary metric | زيارات الصيدليات | عدد زيارات الصيدليات بعد دمج تقارير الصيدلية نفسها والمالك الفعلي نفسه وتاريخ الزيارة نفسه، ضمن نطاق النشاط المعروض. |
| [x] `all_records` | Submitted + draft records total | التقارير والمسودات معاً | مجموع عدد التقارير المرسلة وعدد المسودات في النطاق المعروض. ليس عدد زيارات؛ لا تُدمج فيه التقارير المتكررة. |
| [x] `representatives` | Representatives total | عدد المندوبين | عدد المندوبين في قائمة الاستجابة المسموح بها، بمن فيهم من ليس لديه نشاط. ليس عدد المندوبين الذين سجلوا زيارة، ولا يتقلص بالضرورة إلى مندوب الفلتر المختار. |
| [x] `rep_name` | Every representative breakdown name | مندوب النشاط | اسم المندوب الذي تُنسب إليه التقارير وفق المالك الفعلي: مندوب التقرير، أو مندوب العميل عند غيابه. إعادة تعيين العميل لا تنقل ملكية التقارير التي لديها مندوب محدد. |
| [x] `manager` | Every representative breakdown manager | مدير المندوب | اسم المدير المرتبط بالمندوب في البيانات المتاحة. غياب الاسم يعني أن المعلومة غير متاحة، ولا يثبت عدم وجود مدير. |
| [x] `rep_reports` | Every representative breakdown report count | تقارير هذا المندوب | عدد التقارير المرسلة المنسوبة لهذا المندوب ضمن الفترة والفلاتر المطبقة. كل تقرير يُحسب منفرداً ولا يشمل المسودات. |
| [x] `rep_visits` | Every representative breakdown visit count | زيارات هذا المندوب | عدد الزيارات المحتسبة لهذا المندوب بعد دمج التقارير بحسب نوع العميل ومعرّفه والمالك الفعلي ويوم الزيارة، ضمن النطاق المعروض. |
| [x] `rep_drafts` | Every representative breakdown draft count | مسودات هذا المندوب | عدد تقارير المسودة المنسوبة لهذا المندوب ضمن الفترة والفلاتر المطبقة. لا تدخل في التقارير المرسلة أو الزيارات. |
| [x] `counting` | How visits are counted expansion heading/action | كيف تُحسب الزيارات | يفتح أو يطوي شرح قواعد العد دون طلب بيانات أو تغيير الفلاتر. التفصيل يوضح سبب اختلاف التقارير والزيارات والعملاء المختلفين. |
| [x] `counting_note` | Expanded visit-counting explanation | قواعد العد وحدودها | تُدمج التقارير المرسلة لنفس نوع العميل ومعرّفه والمالك الفعلي وتاريخ الزيارة. الهدايا مستبعدة. تقرير دون عميل واحد أو مالك قابل للتحديد يبقى في عدد التقارير ضمن الفترة لكنه لا يدخل الزيارات. التاريخ المفقود لا يُختلق. هذه مؤشرات سير عمل وليست تحققاً مستقلاً من حضور ميداني. |
| [x] `activity` | Activity tab | تبويب النشاط | يعرض التقارير والزيارات معاً حسب اليوم أو الأسبوع من البيانات المحملة. فتحه لا يطبّق اختيارات الفلاتر ولا يطلب تفاصيل العملاء. |
| [x] `coverage` | Coverage tab | تبويب التغطية | يعرض قائمة العملاء الحالية المسموح بها وفئات التغطية. يحمّل أول صفحة من التفاصيل عند الحاجة، باستخدام آخر نطاق مطلوب دون تطبيق تعديلات الفلاتر غير المرسلة. |
| [x] `daily` | Daily selector | العرض اليومي | يجمع التقارير والزيارات حسب تاريخ الزيارة لكل يوم في الفترة المطبقة، بما فيه الأيام ذات العدد صفر. يبدّل العرض محلياً دون طلب جديد. |
| [x] `weekly` | Weekly selector | العرض الأسبوعي | يجمع الأيام من الاثنين إلى الأحد، مع قص أول وآخر أسبوع عند حدود الفترة المطبقة. المدى المكتوب هو المدى الفعلي المشمول، وتبقى الأسابيع دون نشاط. لا يطلب بيانات جديدة. |
| [x] `period` | Period column heading and EVERY day/week row range | اليوم أو مدى الأسبوع | تاريخ الزيارة في العرض اليومي، أو أول وآخر يوم مشمولين في الأسبوع. الأسبوع من الاثنين إلى الأحد ويُقص عند حدود الفترة؛ ليس بالضرورة سبعة أيام. |
| [x] `period_reports` | Reports column heading and EVERY activity-row report count | تقارير الفترة الفرعية | عدد التقارير المرسلة في اليوم أو مدى الأسبوع المقابل ضمن الفلاتر المطبقة. لا يشمل المسودات، والصفر يعني عدم وجود تقارير مشمولة في ذلك الجزء من الفترة. |
| [x] `period_visits` | Visits column heading and EVERY activity-row visit count | زيارات الفترة الفرعية | عدد الزيارات بعد دمج تقارير نفس العميل ونوعه ومالكه ويوم الزيارة داخل اليوم أو الأسبوع المقابل. الصفر يعني عدم وجود زيارات محتسبة، وليس بالضرورة عدم وجود تقارير غير صالحة لعد الزيارات. |
| [x] `eligible` | Eligible roster total | العملاء المؤهلون | كل العملاء في القائمة الحالية المسموح بها بعد فلاتر المندوب والمحافظة والنوع والتصنيف الحالي والحالة. العدد كامل من الخادم، وليس عدد الصفوف المحملة. ذوو الزيارات خلال الفترة مع من دون زيارات خلالها يساويان هذا العدد. |
| [x] `reported_in_period` | Visited total AND visited-view selector | لديهم زيارة مسجلة خلال الفترة | عملاء القائمة المؤهلة الذين لديهم تقرير مرسل في الفترة المطبقة. يحتسب العميل مرة واحدة ويشمل تاريخه قبل إعادة تعيينه. اختيار الفئة يطلب تفاصيلها، ولا يطبّق تعديلات الفلاتر غير المرسلة. |
| [x] `not_recorded_in_period` | Unvisited total AND unvisited-view selector | دون زيارة مسجلة خلال الفترة | عملاء القائمة المؤهلة الذين لا يوجد لهم تقرير مرسل داخل الفترة المطبقة، ولو كانت لهم زيارات خارجها. اختيار الفئة يطلب تفاصيلها. هذه الفئة مكملة لفئة الزيارة خلال الفترة ولا تتداخل معها. |
| [x] `no_recorded_for_days` | Inactivity total in More details AND inactivity-view selector | انقطاع التسجيل لعدد أيام محدد | عملاء آخر تقرير مرسل لهم في أو قبل التاريخ المرجعي ناقص عدد الأيام المحدد، ويشمل من لا تاريخ مسجلاً له حتى المرجع. اختيار الفئة يحمّل تفاصيلها. قد تتداخل مع زار خلال الفترة إذا كانت الفترة طويلة؛ لا تجمعها مع الفئات الأخرى. |
| [x] `no_recorded_reports` | No-history total in More details AND no-history-view selector | دون تاريخ زيارة مسجل | عملاء ليس لهم تقرير مرسل بتاريخ زيارة في أو قبل التاريخ المرجعي. لا يعني ذلك استحالة وجود تقرير بعد المرجع. هذه الفئة داخلة في فئة الانقطاع لعدد أيام، وقد تتداخل مع عدم الزيارة خلال الفترة؛ لا تجمع أعدادها. |
| [x] `ownership_note` | Current roster versus historical ownership explanation | لماذا تختلف التغطية عن النشاط | التغطية تتبع تعيين العميل الحالي وتشمل سجله قبل إعادة التعيين. النشاط يتبع المالك الفعلي للتقرير التاريخي. كما أن حالة العميل تحدد قائمة التغطية فقط؛ لذلك لا يلزم تطابق أعداد العملاء بين القسمين. |
| [x] `threshold` | EACH 7 / 14 / 30 / 60 / 90 / 180 day selector | عدد أيام الانقطاع | يغيّر حد الانقطاع ويحدّث النتائج باستخدام النطاق المطلوب، دون تطبيق تعديلات الفلاتر. المقارنة مع التاريخ المرجعي وليست دائماً مع اليوم. المساواة بالحد مشمولة، ومن لا تاريخ له مشمول أيضاً. |
| [x] `coverage_context` | Displayed coverage view description | فئة التفاصيل وتاريخها المرجعي | يعرض الفئة وعدد الأيام والتاريخ المرجعي للاستجابة المعروضة فعلاً، لا طلباً قيد الانتظار. المرجع هو نهاية الفترة. آخر زيارة والأيام المنقضية والانقطاع محسوبة حتى هذا التاريخ، لا حتى لحظة فتح الشاشة. |
| [x] `reference_date` | Displayed coverage reference date | التاريخ المرجعي للتغطية | هو نهاية الفترة المطبقة في هذه الاستجابة. يُبحث عن آخر زيارة مسجلة في أو قبل هذا التاريخ وتُحسب منه أيام الانقطاع. قد يكون تاريخاً ماضياً أو مستقبلياً؛ ليس بالضرورة تاريخ اليوم. |
| [x] `overlap_note` | Includes no-history customers note (inactivity view) | الفئات المتداخلة | فئة الانقطاع تشمل من لا تاريخ مسجلاً له، وقد تتداخل مع فئات الفترة. لا تجمع الفئات الأربع. وحدهما عدد من لديهم زيارة خلال الفترة وعدد من دونها يقسمان العملاء المؤهلين دون تداخل. |
| [x] `load_details` | Load customer details action (details not loaded) | تحميل تفاصيل العملاء | يطلب صفحة تفاصيل التغطية للفئة المختارة عند عدم تحميلها بعد. الأعداد الإجمالية محسوبة مسبقاً على الخادم ولا تعتمد على فتح التفاصيل. |
| [x] `pagination` | Full matching customer count and current/total page numbers | عدد العملاء والصفحة | العدد هو إجمالي العملاء المطابقين لفئة التغطية المعروضة على الخادم. رقم الصفحة يحدد الجزء المعروض، حتى ٢٥ عميلاً لكل صفحة. لا تُحسب الإجماليات من هذه الصفوف فقط. |
| [x] `previous` | Previous customers pagination action, including disabled state | صفحة العملاء السابقة | يحمّل الصفحة السابقة من فئة التغطية باستخدام النطاق المطلوب. يتعطل عند أول صفحة أو أثناء التحميل. لا يطبّق تعديلات الفلاتر غير المرسلة. |
| [x] `next` | Next customers pagination action, including disabled state | صفحة العملاء التالية | يحمّل الصفحة التالية من فئة التغطية باستخدام النطاق المطلوب. يتعطل عند آخر صفحة أو أثناء التحميل. الإجماليات تشمل جميع الصفحات. |
| [x] `empty` | No customers in this view message (loaded empty page) | لا توجد صفوف مطابقة | لم تُرجع الاستجابة صفوفاً لهذا العرض في نطاق النتائج المعروض. لا يعني ذلك أن كل بيانات النظام فارغة. راجع الفترة والفئة والفلاتر المطبقة. |
| [x] `customer_name` | EVERY customer-row name | اسم العميل | اسم العميل في القائمة الحالية المسموح بها. الاسم المفقود يعني أن المعلومة غير متاحة. استخدم فتح بطاقة العميل للاطلاع على التفاصيل المسموح بها. |
| [x] `customer_type_field` | EVERY customer-row type | نوع العميل في الصف | يحدد إن كان العميل طبيباً أو صيدلية. يُعد كل نوع بشكل مستقل حتى لو تطابق الاسم أو المعرّف بين النوعين. القيمة غير المتاحة لا تُفترض صيدلية. |
| [x] `customer_classification` | EVERY customer-row classification | تصنيف العميل الحالي | التصنيف الحالي المستخدم في فلاتر التغطية والنشاط؛ قد يختلف عن التصنيف وقت الزيارة. غير مصنف يعني أن التصنيف غير محدد، وليس درجة صفر. |
| [x] `customer_rep` | EVERY customer-row current representative | المندوب المعيّن حالياً | المندوب الحالي لهذا العميل، وقد يختلف عن صاحب التقارير القديمة. غياب الاسم يعني عدم توفر اسم المندوب، ولا يثبت عدم وجود تعيين. |
| [x] `area` | EVERY customer-row area | منطقة العميل | المنطقة المسجلة لهذا العميل في بياناته الحالية. إذا لم تتوفر قيمة فلا نفترض منطقة معينة؛ هذا الحقل وصفي ولا يغير الفلاتر. |
| [x] `status` | EVERY customer-row operational status, including missing value | حالة العميل الحالية | الحالة التشغيلية الحالية للعميل التي تحدد دخوله في قائمة التغطية وفق فلتر الحالة. غيابها يعني أنها غير متاحة؛ لا يُعامل تلقائياً كنشط. |
| [x] `last_visit` | EVERY customer-row last recorded visit, including no history | آخر زيارة مسجلة حتى المرجع | أحدث تاريخ زيارة في تقرير مرسل لهذا العميل في أو قبل التاريخ المرجعي المعروض، بما فيه قبل إعادة تعيينه. غياب التاريخ يعني عدم وجود تاريخ مؤهل مسجل حتى المرجع؛ لا يُستبدل بصفر أو بتاريخ اليوم. |
| [x] `elapsed` | EVERY customer-row days since visit, including missing value | الأيام منذ آخر زيارة مسجلة | الفرق بالأيام بين التاريخ المرجعي وآخر تاريخ زيارة مؤهل مسجل. صفر يعني اليوم المرجعي نفسه. عند غياب تاريخ الزيارة لا يمكن حساب الفرق وتظهر قيمة غير متاحة، وليس صفراً. |
| [x] `open_customer` | EVERY customer-row Open customer card action, including disabled state | فتح بطاقة العميل | يفتح بطاقة الطبيب أو الصيدلية عبر مسار العرض الموجود وبالصلاحيات نفسها. لا يطبّق الفلاتر ولا يغير أرقام الملخص. يتعطل إذا لم يتوفر معرّف أو نوع صالح للتنقل. |
