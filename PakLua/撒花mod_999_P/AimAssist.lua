-- RocoMods/AimAssist (#72 v25): 丢球自动瞄准 — 激活官方埋藏的 SceneUtils.AutoHoming 自寻的
-- 逻辑(官方仅DebugTabThrow调试页可开), 并把官方"球点1000内任意NPC"的目标选择收紧为
-- "最近的野生精灵"(官方QueryNPCInRange会锁到商人等无关NPC, 且循环里首个命中即返回).
-- v24: 范围5000; 排除结算中精灵=包装CatchPetComponent类表, BUSY弱表按viewObj跟踪
--   (StartCatchPetInner标记 → OnCatchFinished/EarlyReturn清 → OnCatchRsp失败路径补清,
--   20s兜底过期). v23三条标记(ThrowSession/DisappearSkillPath/bDisappearPerform)实测全无效.
-- v25修死因: v24实测自瞄全灭(log实证: bound/挂钩信标齐全但零AIM lock, 且上一会话bound
--   刷27遍) — SceneUtils表被官方热重载换新, 出手技能EndThrowAbility(:7 require, :240
--   动态调用)仍持旧表引用, 而慢轮询bind包的永远是package.loaded里的最新一代新表 →
--   出手代码调不到包装. v23每帧重试恰好包在旧代上才碰巧能跑.
--   正解=经api.ext.class_hooks注册"SceneUtils"模式钩子: 底座包装了_G.require, 任何模块
--   require SceneUtils的瞬间(on_module同步路径)先把表包好再交出 → 出手代码拿到的表必然
--   带包装; ReloadFile热重载的新表也经同一管线再触发. 120帧兜底直查保留.
-- ←(左方向键) 开/关. 投掷协议全走官方原路: 球是真实UE弹道(HomingTargetComponent),
-- 服务器看到的落点/飞行距离即真实值, 无任何伪造.
-- v26: 范围3000(用户指令); 出手时刻诊断信标 + BUSY标记/清除信标 + EndThrowAbility出手探针.
-- v27: v26日志实证管线通(每出手GetAutoHoming被调1次)但83个NPC零命中 → 死因在野怪判别式:
--   base_conf_id非proto字段恒nil, height亦不可靠. 换官方判别式(BP_NPCCharacter_C:149同款):
--   serverData.npc_base存在 + npc:IsPet()为真; skip信标带逐原因计数(销毁/无view/会话中/
--   无npc_base/非宠/无坐标), 若仍零命中计数直接指明死因.
-- v28: v27日志实证"会话中=102/103" — npc.ThrowSession对几乎所有NPC恒非nil(UE对象引用
--   残留; 官方代码都再查IsRecycling/IsDestroyed状态才敢信真值), 该检查挡住全部野怪.
--   删ThrowSession/DisappearSkillPath检查(对结算排除本就无效: 在球上不在精灵上),
--   结算排除全权交给BUSY.
-- v42: 名字筛选 — AimFilter.txt(v44.1起在 Desktop/rocomods/config/), 只锁名字匹配的
--   精灵. 每行一个名字或|分隔, 子串匹配(写"恶魔狼"=所有名字含"恶魔狼"的);
--   #开头的行是注释; 空文件/无文件=不过滤照常全锁. 游戏运行中改文件约2秒热生效
--   (tick重读, 内容签名没变不重复解析).
-- v43: 官方软锁同筛选化 — 用户报告"筛选的精灵暂时不在场时快速丢球仍拐向其他精灵".
--   根因不在homing: 官方还有第二条瞄准通道 ScenePlayerThrowBuff:UpdateDirection(:421
--   读ThrowInfo.AutoAimNPC=MainUIModule:GetAutoAimNPC的TopK最近任意精灵), isFast快速
--   丢球时Direction直接指向该精灵, CalculateVelocity原样继承 → 球直线飞进非筛选精灵.
--   修复=挂钩ScenePlayerThrowBuff包UpdateDirection: FILTER激活且软锁目标不过
--   filter_pass时置nil(官方nil分支=相机准星方向), 摘一次信标.
-- v45: 拟真失误(用户指令,防检测) — 失误率配置合并进AimFilter.txt第一行
--   "miss=10-23"(每球在该区间随机浮动; 单值miss=15=固定15%; miss=0=关闭; 无该
--   行=默认10-23; 文件缺失自动重建默认). 失误球=不homing走官方CalculateVelocity
--   弹道(OnThrow:253分支), 出手方向偏到目标旁2.5~6m空地(AngleOffset按官方锁靶
--   距离补偿公式-(d-300)/500同款), 服务器收到的throw_velocity同样偏=两端一致.
--   注入点=ThrowBuff.UpdateDirection包装: EndThrow:176与OnThrow:235两次调用
--   复用同一次掷骰(inThrow释放边沿触发, 仅本地玩家), GetAutoHoming在失误窗口
--   (90帧)内返回false. 失误信标+会话失误/出手计数.
-- v46: 自动丢球(用户指令) — 进瞄准态(WPST_AIMTHROWING)自动出手.
--   v46.1在OnBegin包装里同步调EndThrow → 实测球黏手卡死(用户报告): OnBegin本身是
--   buff系统在挂载WPST_AIMTHROWING状态的调用栈里执行的(OnBegin:95 RefreshStatus),
--   栈内同步EndThrow把挂到一半的同一个状态又移除(EndThrow:188 remove_status循环),
--   状态机撕裂. 官方手动松手永远来自输入事件(ThrowAbilityHelper.HandleStatus:35
--   SendEvent(ON_END_THROW,true)→EndThrow), 至少晚OnBegin几帧. v46.2: 一律走tick
--   调度器 — OnBegin只排计划(瞬发=3帧后, auto=秒数×60帧), 到点验冷却+瞄准态仍在
--   +未出手, 经官方同款事件owner:SendEvent(ON_END_THROW,true)派发(取不到事件枚举
--   才退回直调EndThrow). AimFilter.txt "auto=秒数"=拟人延迟(区间随机/单值固定),
--   "auto=0"=彻底关闭, 无该行=瞬发. 强度=球配置定值(BallInfo.Strength, 不随按住
--   时长)→瞬发无损. 仅本地玩家+非LocalMode+球在手; 全局1.5s冷却防按住连发刷球
--   (服务器可见,铁律); 玩家已取消(LocalThrow移除状态)则丢弃计划, buff弱引用+超时清.
-- v47: 全自动丢球(用户"我是让你自动丢我不用按住"+默认关): 起手入口=ThrowAbilityHelper
--   :HandleStatus(caster) — 官方"按丢球键"的等价调用(ThrowAbilityHelper:32-38会先结束
--   已有瞄准再Base.HandleStatus施加状态=起手; BP_WorldLocalPlayer TestRide:244对
--   RIDE_ALL就用helper:HandleStatus起手骑乘), CanCastAbility(caster,nil)==0预检.
--   循环: PageDown总开关(进游戏默认关, 用户指令) → 战斗外+未瞄准+选球有效(gid>=0,
--   防LocalMode空手瞄准) → 30帧节流scan筛选目标(复用miss同款扫描) → HandleStatus
--   起手 → 3秒内见到WPST_AIMTHROWING=成功(释放已由v46.2调度器接手) → 两球间隔
--   GAP 3~5秒随机(防服务器频控踢线, 13023/中控铁律); 3秒没见到=失败, 连续3次→自动
--   关+提示(球没选/没球). 诊断: beacons已静音 → rocomods/config/aim_auto.log文件日志
--   (toggle/起手/成功/失败全记).蓄力说明: 瞬发=charge_level 0档(ThrowSession:104默认
--   0, 引擎按住时长写入) — 服务器侧是否影响捕捉率不可见.
-- v47.1(用户"和手动丢球发给服务器的信息一样吗?务必查清楚"): 静态链闭合 — 起手
--   HandleStatus与松手ON_END_THROW都与手动同函数; EndThrowAbility:Start的Success
--   参数=buff:EndThrow:188 RemoveStatus透传 → 整条下游(动画→OnThrow→球起飞→
--   ThrowSession:SetInAir→BEGIN_THROW_REQ)由状态移除事件驱动, 与触发方无关.
--   加ZoneServer实例出包监视: 512/514/516/518/6530全记aim_auto.log并按MOD_UNTIL
--   窗口标注[自动]/[手动], 游戏内两颗球逐包对照实证. 唯一wire差异=charge_stage
--   (蓄力档): 瞬发=0档≡手动快点(非长按); ①AST_INIT_AIM→②AST_END_THROW间隔
--   ~50ms≡快速点击节奏.
-- v47.2(用户): PageDown游戏不收录实测不触发 → 废弃; 自动丢球并入←总开关
--   (autoon=1时: 进游戏即自动开+←同步切自瞄/自动; 缺省=纯自瞄老行为); GUI加autoon行.
-- v47.3(用户"自动丢球根本没有生效,人物没执行丢球指令"): 两处根因修复 —
--   (a)v47.2把←切自动耦合在autoon上, 没写autoon=1时←根本开不了自动=必然"没生效";
--   改←永远同时切自瞄+自动(autoon只定启动初值). (b)起手循环四条静默门(无lp/
--   无目标/未选球/CanCast拒绝)无声return零日志=卡哪看不见; 全部接gate_log节流
--   日志(同因10秒一条), 下次一眼定位卡点.
-- v47.4(用户"还是无法自动丢球+E已选好球", aim_auto.log实证真凶): in_battle门
--   写错 — 属性.isInBattle从Lua拿到的是函数值恒truthy → not not恒true → 起手循环
--   自BattleManager加载起被永久跳过(日志实证: 仅早窗漏进一条"无view=58", 之后
--   玩家鲸旁手动丢球循环零日志). 修=ChessSweep实战同款 `BattleManager:IsInBattle()`
--   方法调用(冒号), pcall失败默认"战斗外"放行(起手各步独立pcall+CanCast门兜底).
-- v47.5(用户指令): 两球间隔可配 — AimFilter.txt "gap=3000-5000"=ms区间随机(单值=
--   固定, 缺省3000-5000, 夹200~60000; 删行回默认), GUI加gap行+autoon改开/关单选.
-- v47.6(用户"还是没有自动丢球"+log归位): v47.5实测游戏装的是新pak(sha实证)但按←后
--   起手循环仍零日志 → 唯一解释=整段大pcall吞了某行异常(gate_log没机会跑) → 全部
--   改"错误本身落日志"(确认/扫描两段pcall都记err) + in_battle挡/瞄准态两道静默门也
--   落日志(节流) → 本版日志必说话. 日志挪Desktop/rocomods/log/aim_auto.log(ROCO_LOG_DIR).
-- v47.7(用户实测一击抓真凶): log报"attempt to index a nil value (field 'AbilityID')"
--   → AbilityID根本不是全局, 是require模块(官方ScenePlayerThrowBuff:4-5实证:
--   local AbilityID=require("..Ability.AbilityID") + AbilityHelperManager同法);
--   v47起误当_G.AbilityID用=nil索引抛错被大pcall吞(v47.6前零日志根因).
--   修=两模块都pcall require再取AID.AIM_THROW.
-- v47.8(用户指令): 自瞄进游戏默认关(原默认开) — ENABLED=false起步; autoon=开=启动
--   即开整套(自瞄+自动一起, 只开自动没自瞄=丢直球不合理); ←随时可切.
-- v47.9(用户纠"autoon是丢球的开关不是整套开关"): 撤销v47.8的autoon启动即开 —
--   启动恒全关; ←=总开关切自瞄, autoon=1才让自动丢球随←一起工作(=丢球参与开关);
--   autoon=0/缺省 → ←纯自瞄(丢球手动).
-- v47.10(用户"球还是没丢出去", 01:32日志: 起手已发→出手成功→瞄准态挂27秒不松):
--   起手链全通, 卡在释放段(v46.2时代代码零日志, 排了没发/压根没排无法区分).
--   排程与释放全程落日志: OnBegin排程成功/跳过原因; 释放尝试带inThrow/
--   statusComp/瞄准态实值; SendEvent vs 直调EndThrow; pcall错误本身; 冷却跳过;
--   超10秒作废. buff订阅链已实证(owner:AddEventListener(ON_END_THROW,EndThrow),
--   buff:45/80) — 理论通, 等下一轮日志定位实际卡点.
-- v47.11(用户"你看日志吧", 01:43日志: 起手全通但OnBegin包装排程成功/跳过日志零条
--   =isl(owner.isLocal)静默分支被走, v47.10恰好没给该分支留日志): 释放改主路径=
--   确认循环自驱(AUTO_STATE 1→2: 起手确认见瞄准态→定AUTO_RELEASE_AT→到点经
--   lp:SendEvent(ON_END_THROW,true)释放, lp=GET_LOCAL_PLAYER实体已被HasStatus
--   实证可用; 不再依赖OnBegin包装/owner.isLocal/AUTO_SCHED); 扫描分支见瞄准态在挂
--   (用户手动起手)也接管(0→1) → 手动丢球同样自动松. OnBegin包装降级兜底, 跳过
--   分支补isLocal原值日志. AUTO_SCHED保留(双方以瞄准态是否还在互斥, 同步移除
--   不双发).
-- v47.12(01:51日志: SendEvent(ON_END_THROW)发100+次, 瞄准态纹丝不动, 球始终没
--   出手 — 官方EndThrow(ScenePlayerThrowBuff:161)内部某环死掉但错误进不了
--   aim_auto.log; 游戏自家bqLog 11-05后已加密解不开): ①释放主路径改直调
--   buff:EndThrow(true), 取buff用官方EndThrowAbility:27同款
--   `buffComponent:GetBuff("ThrowBuff")`, pcall住→真实报错直接落我日志; 派发前
--   先dump诊断字段(inThrow/LocalMode/SkillInfo/ThrowInfo/BallLua/Strength);
--   inThrow=true(上次EndThrow中途死掉的锁, 官方OnFinish没跑成)先清再调;
--   直调报错才退回SendEvent. ②派发后30帧验证窗(AUTO_STATE=3): 瞄准态还在=
--   释放无效计数, 连续8次自动停机(防持续刷包); 消失=确认成功. ③_G.Log.Error
--   镜像进aim_auto.log — 官方链路内部报错从此可见.
-- v47.13(02:03日志实锤两案): ①释放诊断buff=nil但瞄准态在lp.statusComponent + 官方
--   Log.Error"同步协议异常:重复初始化投掷buff"(每5s一次=服务器心跳重发init, C++同步
--   层拒绝; Lua源无此串) → buff不在lp实体上(v47.10 OnBegin包装owner.isLocal=false
--   同证owner≠lp) → buff查找改双路由: A=lp.buffComponent直取, B=AIM_THROW
--   ability.caster.buffComponent(官方EndThrowAbility取buff同款); 路由信息全落日志.
--   ②释放~0.35s一发=COOLDOWN 90帧只挡0.35s → tick帧率远超60(高刷屏), 全部秒→帧
--   换算改按GetWorldDeltaSeconds实测fps折算(冷却1.5s/瞬发50ms/验证0.5s/间隔ms/
--   起手确认3s), 修掉高频刷包踢线风险.
-- v47.14(02:10日志终审: bc1/ability/caster/bc2全存在且caster=lp, 但GetBuff
--   ("ThrowBuff")两条路由都=nil → HandleStatus只加状态不启ability, ThrowBuff
--   压根没被创建, EndThrow/SendEvent全是对空气发力): 释放整段换官方"道具球命中"
--   等价物=StartCatchPet — BP_NPCCharacter_C:592道具球命中路径不进战斗直捕捉:
--   `item.sceneCharacter:EnsureComponent(CatchPetComponent):StartCatchPet(目标)`,
--   StartCatchPetInner自己组ZoneSceneEndThrowReq(THROW_BAGITEM+CATCH, 514)带
--   球.ThrowSession的GID/throw_id直发服务器+ThrowManagementComponent:StartCatch.
--   球实体=官方NPCModuleCmd.CreateThrowBagItem现造(ChangeBall同款, Session内含),
--   上一发先DeleteThrowPetBall回收(MY_BALL跟踪); 发前ThrowUtils.CheckCanCatch
--   预检(拒绝类型落日志); 发后客户端RemoveStatus(WPST_AIMTHROWING)复位姿势;
--   验证=ThrowManagementComponent:IsCatching()或瞄准态解除. 起手HandleStatus(512)
--   原样保留=服务器侧投掷会话照开.
-- v47.16(v47.15实测两bug: ①球飞出去了但=普通球抓不了任何精灵+服务器2079拒;
--   ②←关掉后没释放任何操作, UI全点不动): ①根因=选球表cur_selected_throw_item
--   只有gid+type没有id(ProtoMessage:newThrowItemInfo实证), 直接喂CreateThrowBagItem
--   =引擎按缺省建普通球, 514的gid/item_conf_id跟服务器已同步的选中道具对不上.
--   修正=按cur_selected_gid查真背包道具(官方命令BagModuleCmd.GetBagItemByGid,
--   形状含id/gid/num, ChangeBall:239 BallID=item.id同款), 查不到/数量0→兜底
--   GetPlayerThrowBallList第一颗; 用球id/gid/num落日志. ②开关/停机补官方
--   OnFinish(ScenePlayerThrowBuff:273-307)+RecoverView(:400)等价解锁:
--   状态按EndThrow(:161)取消路先RefreshStatus(AST_END_THROW,成功=false)再摘,
--   UI_SHOW_AIM_JOYSTICK(false)+ShowFrontSight(false)+SetAimThrowState(false)
--   +bOverRotator=false+俯仰偏航钳制复位+ChangeThrowAimStat(false)
--   +SetIsMoving(false,"Aim")+MY_BALL回收; ←开也清(防上局残留锁), 两处停机同挂.
-- v47.17(v47.16日志: 选球已对(id=100003→切球id=100272都跟手), 但服务器
--   "catch failed with ret_code 50079"=ErrorCodeDesc[50079]
--   ERR_SCENE_NOT_FOUND_BEGIN_THROW_INFO="找不到开始投掷信息"; 用户所见=球没抛
--   抛物线直接播"没命中飞回手中"动画): ①根因=官方流球离手时ThrowSession:SetInAir
--   (:580)发ZONE_SCENE_BEGIN_THROW_REQ(:532 gid/throw_id/throw_type/item_conf_id
--   +charge_stage), 我们的流只发514没有BEGIN → 服务器无投掷记录=拒. 修正=释放时序
--   照抄官方: 球挪玩家位→sess:SetInAir()(发BEGIN+InAirPosition=出手点)→球挪目标位
--   →StartCatchPet(514, fly_distance=真实投掷距). ②验证假成功修掉: IsCatching在
--   服务器拒时也=true(StartCatchPetInner无条件缓存Session) → 6连拒全"确认"=1s一发
--   刷服务器(GAP失效); 改OnCatchRsp钩子落LAST_CATCH_RSP, 验证=应答码(0=受理/≠0=拒
--   /3窗无应答=无效, 8连拒停机). ③帧率实测换正主: GetWorldDeltaSeconds=世界步长
--   (恒1/60)≠tick速率 → os.clock测NOW推进速率(0.7/0.3 EMA), 世界步长降兜底 —
--   GAP/冷却换算从此真准.
-- v47.18(用户两问: ①"包和官方左键是不是一模一样? 游戏里看不到球的轨迹" — 答:
--   协议消息同官方但球是瞬移的不是真飞的, 轨迹自然没有; ②"延迟是不是固定1秒?
--   单位改ms" — 是, auto=原秒单位+起手段×60硬编码漏改): ①释放改真实弹道发射
--   整链官方化: 球放身前出手点(+前向150+高80)→SetInAir(发BEGIN_THROW=官方
--   ThrowSession:532/580同款)→ProjectileMovement按弹道初速真发射(可见抛物线)
--   →撞精灵触发官方BP_NPCCharacter_C:OnThrowItemEnter(:592)→官方EnsureComponent
--   +StartCatchPet→官方514全真值→未命中落地官方自回收. mod只算弹道初速:
--   T=dist/3500(0.4~1.2s), 水平=(终点-起点)/T, 垂直+0.5*g*T(g=980);
--   FVector分量大写(.X/.Y/.Z, BattlePlayer:1187实证). 验证改: 6窗(3s)无应答=
--   未命中(正常miss不计失败, N_MISS统计), 只有应答码≠0才计8连拒停机;
--   删"瞄准态解除=成功"分支(发射后状态即摘, 恒假阳性). ②auto=改毫秒
--   (夹0~10000; 两处调用点/1000×FPS_EMA, 起手段×60漏网同修), 缺省仍瞬发;
--   RocoModConfig标签同步改ms.
-- v47.19(用户: "蓄力做成配置 正态分布吧 我觉得这里会出事" + "自瞄会锁到别人
--   战斗中的精灵"): ①蓄力档配置 charge=均值,标准差 → 每球Box-Muller正态采样
--   (round夹0~2), SetChargeLevel(档+1)喂给BEGIN_THROW(ThrowSession:549
--   charge_stage=GetChargeLevel()-1, charge_level默认0=恒0档实锤); 档位联动
--   球速(3500+档×700, 高档投得快=官方蓄力手感); 单值=恒定档; 0/缺行=0档瞬发.
--   ②scan()加战斗过滤: IsLogicStatus(SALS_FIGHTING)跳过(官方CheckCanCatch
--   同判据→CRT_REJECT_STATUS_MUTEX=日志type=7) — 别人战斗中精灵视野内可见,
--   之前反复锁定同一只+CheckCanCatch连拒死循环.
-- v47.21(用户: "配置标记清楚 出手蓄力时间范围毫秒标最大最小 / 球出手后多少ms
--   可以下一个球 / 自动丢球和出手蓄力是同一个东西?" + "球直接穿过精灵并没有
--   捕捉" + "10-23失误率没生效" + "刚进游戏不看手上是什么球直接高级球出去 /
--   手不是丢球模式要像按E那样切到丢球模式(官方记住上次球)"): ①配置模型重定义:
--   auto=与charge=本是同一事(起手→出手等待=蓄力时间) → 合并为唯一配置
--   charge=最小-最大(毫秒)每球随机, 档位按时间推导(<0.5s=0档,0.5~1s=1档,
--   ≥1s=2档=与真实蓄力手感一致, 包里charge_stage天然对上); auto=行废弃静默
--   忽略+播报; gap=球出手后到下一球的间隔ms(不变). ②球穿模修复: 官方命中=
--   宠物BP碰撞overlap事件(BP_NPCCharacter_C:OnThrowItemEnter蓝图资产内绑定,
--   mod造的球无人监听overlap) → state=3每帧测球↔目标距<160 → 代触发官方命中
--   支逐字同款(球实体EnsureComponent(CatchPetComponent)+StartCatchPet(目标),
--   AUTO_HIT_SENT防重). ③官方补发两条状态刷新(服务器端与手动丢包序完全对齐):
--   AST_BALL_CHANGE(throw_item_type/throw_ball_id/throw_session_id+ADD_THROW_
--   SESSION_ITEM, 官方ChangeBall:262-270逐字段) + AST_END_THROW(is_throw_success
--   +throw_velocity=ClientPos2ServerPos(实际初速), 官方EndThrow:181-187);
--   摘状态改官方END_THROW helper remove_status循环(官方EndThrow同款, 不再单摘
--   AIMTHROWING). ④发射对齐官方OnThrow双分支: SceneUtils.GetAutoHoming()开=
--   homing弹(Velocity清零+HomingTarget=目标根+加速度1e6, 官方"自动瞄准"设置
--   同款); 关=弹道初速; miss球恒弹道+落点偏移(等价官方homing无目标自然落地).
--   ⑤miss=失误率接入自动流(原挂在ThrowBuff释放边沿=自动流根本没这东西): 起手
--   确认时掷骰, 命中→生成随机偏移向量(水平250~700+竖直±60)发射时叠加落点,
--   命中代触发因偏移不触发=球落地=官方miss形态. ⑥起手前看手: cur_selected_
--   throw_item=官方服务器记档"上次丢的球"(登录恢复); 不是球(宠/空手)→官方E同款
--   切丢球模式(UI_SetThrowItem手变球+SendChangeSelectedThrowItemReq选中包发
--   服务器, 默认球=可投列表第一颗=ball_list_priority排序官方E同款).
-- v47.22(用户: "自动丢球比我手动丢球还要慢一点" + "真的确定服务器包一致吗
--   给我准确的回答"): ①提速: 旧固定冷却90帧(1.5s)=慢主因(手动节奏~1-1.5s/球)
--   → 冷却=max(1s, gap)语义并入gap("球出手后到下一球"), gap<1000按1000生效
--   (13023频控→中控1091踢线红线, 结构性保护非建议); verify窗0.5s→0.25s,
--   miss判定8次(2s, 原0.5s×6=3s). ②逐包审计结论: 官方LocalMode起手不发
--   AST_INIT_AIM(OnBegin早退实锤)+蓄力全程无包(UpdateDirection纯客户端数学)
--   → 自动流=与手动同包集同序; v47.21补发的AST_BALL_CHANGE经复查=官方仅在
--   瞄准中途换球(OnBallChange/CheckSelectedPet切宠)才发, 普通丢球从不发
--   (pre-47.21版本无此包也被服务器照收=实证) → 删除, 球身份由起手selection
--   req已覆盖; 两处值源差异如实声明: charge_stage∈{0,1,2}域内按蓄力时间推导
--   (手动=力度曲线), throw_velocity=我方弹道初速(手动=CalculateVelocity曲线值),
--   字段/单位/取值范围同款; miss球落地由官方球实体自身结算(514由命中支发).
-- v47.23(用户指令"出手蓄力取消最小最大的限制/丢球间隔也要取消/启动自动丢球
--   放在出手蓄力的上面"): ①charge原夹0~10000ms取消(配多少用多少, 仅负值归0
--   防脏数据); ②gap原夹200~60000ms取消+冷却1s地板撤除=冷却纯gap换算帧,
--   gap=10-20这类极小值真实生效(=连续丢球), 配置解析播风险警告不拦
--   (13023频控→中控1091踢线机制不变, 用户明示自担); ③GUI: 启动自动丢球行
--   移到出手蓄力上面, gap提示语去掉"别低于1000"改为风险自担表述.
-- v48(用户指令"自动丢球加2个功能: ①命中多少球以后停止 ②自动清理地上的污染精灵"):
--   ①hit_stop=N(0/缺行=不限): state3命中代触发处计数(命中=球到目标<160代触发
--   StartCatchPet那一刻, 与服务器受理无关), 到上限→停机样板(解锁UI+tip"按←重启"),
--   ←重启计数归零. ②clean_polluted(缺行默认1=开, 0=关): 污染精灵=不能球捕, 必须
--   丢宠进战斗打死(用户定死默认打死, 不做捕捉选项). CS子状态机挂在tick内
--   in_battle门之前(战斗中CS=5也要跑): 0待机30帧扫描(is_nightmare反向用=发现
--   即锁定, 复用捕捉扫描同款排除条件) → 1切宠(官方E同款GetSelectedPetGid→
--   GetPetDataByGid→UI_SetThrowItem(PET)+SendChangeSelectedThrowItemReq=516
--   THROW_PET, 等cur_selected_throw_type==THROW_PET生效) → 2起手(HandleStatus
--   AIM_THROW, CanCast预检) → 3丢宠循环(完全复用AUTO_STATE 1→2→3机器, 差异点:
--   miss掷骰跳过=必中/造球=CreateThrowPetBall代替CreateThrowBagItem
--   [ChangeBall:216-219官方宠分支同款]/CheckCanCatch跳过/目标=CLEAN_NPC不重扫)
--   → state3命中代触发分支: CLEAN_MODE→lp:EnsureComponent(PlayerThrowInteraction
--   Component):SubmitBattle(ThrowSession, CLEAN_NPC, nil)[官方宠球命中同款: 组件
--   内部组514(THROW_PET+TRIG_PET_INTERACT+GetBattleOption targetInfo)直发+
--   5s进战监听, ret=0自动回收球] → CS=4等IsInBattle(10s超时回待机重试) →
--   CS=5战斗内攻击(ChessSweep v4.2.3整套移植: dice_input_open指令输入门+
--   press_skill最高伤技能[UI路径OnItemClick→实体直发BATTLE_CLICKED_SKILL伤害
--   降序轮换兜底]+180s看门狗) → 打死出战=击杀计数+tip; 看门狗到→CS=6逃跑
--   (do_escape切0页+OnClickOkButton弹窗OK). 清理期间起手循环让路(手是宠, E切球
--   逻辑会捣乱); 战斗结束手上还是宠→现有起手看手逻辑自动E切回球, 零新代码.
--   无宠→停机+提示(清理需要出战宠). hit_stop计数不含清理球.
-- v48.1(实测14:46日志: 前两次"无宠(nopet)"停机=玩家没在E菜单选过宠GetSelectedPetGid=0;
--   第三次手动选宠后整链全通切宠→丢宠→SubmitBattle→进战斗→打最高伤): ①默认宠=
--   迪莫家族(用户指令"出战精灵默认使用迪莫/圣草迪莫/圣火迪莫/圣水迪莫/圣光迪莫"):
--   E菜单选中宠优先, 没有则玩家宠物列表(GetPetData)按此序精确匹配, 次选名字包含
--   (防改名/前后缀); 手上已是宠(THROW_PET)直接起手不再重选. ②战斗结束主动切回
--   丢球模式(用户"清理完污染以后还需要自己自动切换到E的丢球"): switch_to_ball=
--   UI_SetThrowItem(ITEM)+SendChangeSelectedThrowItemReq, 默认球=可投列表第一颗,
--   CS=5战斗结束/CS=6逃跑完成/强复位三出口都调, 起手看手逻辑仍兜底.
-- v48.2(用户纠: 宠是按123456选的, E只=切丢球模式): 清理选宠规则改为=123456
--   当前选中的宠只有是迪莫家族(clean_pet_is_default)才直接用, 不是→扫宠物
--   列表(GetPetData)按 CLEAN_PET_NAMES 序找; 注释/提示语同步改口径.
-- v48.3(用户): 手上选中的球数量归零(GetBagItemByGid查真背包道具num≤0/查无)
--   →立刻停自动丢球+提示"手上没球了 去购买或者更换", 不再静默等; 起手门每次
--   起手前查, 手上非球且背包一颗球都没有→同样停+提示.
-- v48.4(用户): 清理宠球①不受失误率影响(v48起CLEAN_MODE跳过miss掷骰, 零偏移);
--   ②飞行途中不能碰除污染精灵外的任何东西 → 球Actor碰撞全关(穿过地形/路过宠/
--   障碍, 官方BattleUtils同款SetActorEnableCollision(false)) + 强制homing锁定
--   污染精灵本体(不看官方自动瞄准设置, 1e6加速度官方同款); 唯一交互=距离<160
--   代触发SubmitBattle. 修的是弹道球撞地形/路过宠到不了目标→2s无进战白轮.
-- v48.5(用户): 共享世界里污染精灵可能是好友的=打不了(等好友来清) → 归属判别=
--   官方ThrowSessionManager同款: serverData.base.owner_id vs GET_LOCAL_UIN
--   (nil/0=官方兜底归本地). 清理扫描跳过好友的(只数自己的最近一只), 好友的在
--   射程→10s节流log"继续丢球", 丢球不受影响; 发现log带owner=值做运行时验证.
-- v48.6(用户): 出战宠优先级=罗隐→迪莫家族(列表按此序找); 战斗里我方宠被打死
--   (战斗结束目标还活着=负)→CLEAN_USED标记该宠gid, 本轮(←重启前)选宠全跳过
--   (客户端读不到脱战宠HP, 只能行为侧标记; ←重启=默认全恢复清空标记).
-- v48.8(用户报"好友的污染直接停下来了"): 实证好友污染精灵owner_id也为空 →
--   v48.5判别式兜底认作自己的 → 锁定→切宠→丢宠→SubmitBattle被服务器拒(非本人
--   污染)→CS=4十秒超时回待机→30帧后又锁同一只=清理循环卡死丢球. 修: CS=4超时
--   即标记该只CLEAN_FAIL不可清理, 扫描永跳(计数落10s节流log), ←重启清空可重试.
-- v48.9(用户报"碰见污染没有自动切精灵 弹信息就停下"): log实锤全天"已发切宠"0次
--   /11次无宠停机, 而手上已是宠gid=19140两次直接起手成功 → 名字匹配路全灭
--   (宠名不在罗隐/迪莫家族表). 修: CS=1选宠加兜底=名字全不中→123456选中宠
--   不看名字直接用(玩家自选战斗宠, CLEAN_USED仍生效); 连选中宠都没有才停机
--   +dump宠物列表前20(gid:name)进log诊断.
-- v48.10(用户问"改过名字的为啥不行 没有初始名字么"): 有 — 改名只动petData.name,
--   种族原名恒在 base_conf_id→DataConfigManager:GetPetbaseConf(id).name(官方
--   Handbook/背包/BP_NPCCharacter_C同款). 名字匹配(123456选中+列表扫描)改查
--   两个名字[精确→包含], 改名宠照样认出罗隐/迪莫家族; 优先级不变=罗隐→迪莫家族,
--   v48.9的123456选中兜底保留(用户明示不加序号配置).
-- v48.11(用户报"又停了 ←重启又没问题, 排查"): log死循环实锤00:07:07→00:10:15
--   每秒"发现污染→起手→造宠球失败→回待机". 根因=CreateThrowPetBall有
--   "场上已有球=拒绝新建"guard(CreateThrowBagItem没有→普通球miss从不卡):
--   前一颗miss宠球(零碰撞必中球也会miss=2s无进战超时)飞走后仍活着,
--   残球不删→之后造宠球恒nil. 原删旧球代码放在造球分支之后=造失败
--   return时永远走不到. 修: 删残球挪到造球之前(MY_BALL=nil), 官方
--   ChangeBall:251-253先删SkillInfo.BallLua再造新球同款铁律; ←能修好
--   是因为auto_unlock_ui清残留正好删了这颗残球.
-- v49.5(用户报"自动丢的球无法穿透水下精灵, 手动丢的可以; 而且无论切什么球,
--   自动丢出去都是普通球样貌, 在水面上跟打水漂一样"): 根因=mod丢的根本不是
--   选中的那颗球. NPCModule:GetBallClass(:343)在BallRes[球id]没预热/没加载完
--   时返回通用"Ball"基类(普通球外形+普通物理, BALL_ACT.can_dive潜水参数
--   dive_*全由球Actor的BP在C++侧消费, Lua零消费 → 类不对=潜水全废), 同时
--   才开始异步加载真球资源. 官方手动丢没事=UI选球触发OnThrowItemChange预载
--   (UI_SetThrowItem事件)+瞄准耗时等加载完; mod秒丢等不起 → 每发都是兜底球.
--   修(方案A, 纯客户端, 服务器协议零变化): ①造球前预热=DoCmd(CreateAllBall,
--   球id)=官方BagModuleData:PreLoadAllBallRes同款命令(冷=只起加载不造实体,
--   NPCModule:OnCmdCreateAllBall:4522→GetBallClass); ②就绪门=BallRes[id]:
--   Get()非nil(GetBallClass内部判据同款)才放行造球, 未就绪顺延释放0.25s重试
--   至多4s(门在AUTO_STATE=3之前, 顺延不占验证窗; 超时照丢兜底记log);
--   ③起手确认时也预热(蓄力期正好覆盖加载). 效果=丢出去的就是选中球的真身
--   (切网兜球=网兜球样貌+可潜水, 切普通球=普通球样貌).
--   方案B(保险网): 50079连拒单独计数, 同目标连3次→拉黑5s停打(不再1s一发
--   刷服务器, 13023频控踢线红线; 11-28用户指令60s缩5s); 其它code照旧8连停机;
--   过期拉黑顺手摘除.
-- v49.6(用户实测: "球样子和我选中的是一样了, 但还是会在水上打水漂, 和手动丢的
--   物理逻辑不同"): 预热已生效(样貌=选中球真身)但潜水仍不触发 → 潜水不光看球类,
--   还要看入水方式 — homing模式(Velocity清零+1e6加速度追踪)下球贴水面反复弹跳,
--   球BP的can_dive逻辑接不到正常入水; 手动丢=弹道初速入水→BP原生潜水接管.
--   修: 目标在水中(CheckSurfaceTypeAtLocation==2, 官方TweakStandLocation:152
--   同款判据)时走弹道支(与手动丢物理全同: 真初速→真入水→真潜水→真到宠旁),
--   <160代触发捕捉照旧兜底; 判不出水面(UE静态缺失)照旧homing不回归.
-- v49.7(用户"嗯 做吧"): 伪装宠锁定豁免 — 伪装怪(config.shining_mimic_target≠0,
--   紫陨石同款)一直被is_nightmare排除锁不了, 但官方CheckCanCatchPet:404-436
--   真实规则=隐藏门只在"当前隐身"且手上球ball_wh_mimic不含其hiddenType时才拒;
--   手上球是破伪装球(变幻球100284/狂欢棱镜球100289/奇趣球100290, ball_wh_mimic
--   =3/5)时官方本来就放行. 修: scan()排除分支加豁免 — 仅"纯伪装型"(r_mimic
--   仅此命中, 真噩梦变异位/战斗态仍排除=服务器另拒锁了白锁)且手上球allow表
--   含其HiddenComponent.hiddenType, 或当前未隐身(IsHidden=false=官方无门)
--   时放行进目标池. 球不对→官方CheckCanCatch自然拒→v49.5拉黑5s兜底.
--   CLEAN_MODE(清污染)v50.36起同样豁免纯伪装怪(用户12-07: 伪装精灵被错误识别
--   成污染精灵, 小夜被自动切宠打死实证; 真噩梦变异位命中的伪装怪仍照杀).
-- v49.8(用户"就不能瞬间到吗"→"很好 开工吧"): 真·瞬间档(水中目标支) — v49.6弹道
--   支用了与手动丢同款的解算速度(T=距离/速度, 平均0.9s飞行=用户报"速度变慢"
--   根因; 旧homing时代=瞬到). 修=上报/实速解耦: ①上报throw_velocity
--   (ClientPos2ServerPos解算值)一字节不动(仍=解算弹道速度, 服务器所见与手动
--   丢全同, homing时代已验证时间线类
--   字段服务器从不校验); ②球实体初速改距离/2帧级(Tf=2/FPS_EMA, 出手当帧即
--   贴脸, 观感=旧版瞬到); ③命中判定改分段(prev→cur线段距vs目标<160, 防
--   高速逐帧点位穿隧; 静止球=点距同值), 514仍1~2帧内发; 入水潜水物理保留
--   (球仍穿过水面, 视觉瞬间完成). 失误球/清理homing/陆地homing支全不动.
local M = {}
local ENABLED = false -- v47.8(用户指令): 进游戏默认全关, 按←开(autoon=开=启动即开整套)
local RANGE = 5500  -- 自瞄搜索范围cm(55米); AimFilter.txt range=米 可热改(v49)
local GH_CALLS = 0        -- GetAutoHoming包装被调次数(EndThrowAbility探针读差值)

-- ===== 结算中精灵跟踪 (CatchPetComponent状态机的影子副本) =====
local BUSY = setmetatable({}, { __mode = "k" })
local NOW = 0                -- 帧计数(ext.tick递增)
local BUSY_TTL = 1200        -- 20s@60fps 兜底过期: 硬错误路径无OnCatchFinished

local function busy_key(t)
  if type(t) ~= "table" and type(t) ~= "userdata" then return nil end
  local ok, vo = pcall(function() return t.viewObj end)
  if ok and vo ~= nil then return vo end
  return t
end
local function busy_mark(t)
  local k = busy_key(t)
  if k then BUSY[k] = NOW end
end
local function busy_clear(t)
  local k = busy_key(t)
  if k then BUSY[k] = nil end
end
local function busy_has(npc)
  local vo = npc.viewObj
  if vo == nil then return false end
  local ts = BUSY[vo]
  return ts ~= nil and (NOW - ts) < BUSY_TTL
end

-- ===== v42: 名字筛选 (v44.1: Desktop/rocomods/config/AimFilter.txt) =====
local HAS_ENV = type(os) == "table" and type(os.getenv) == "function"
local FILTER_PATH = (_G.ROCO_CFG_DIR
    or (((HAS_ENV and os.getenv("USERPROFILE")) or "C:/Users/WindH")
        .. "/Desktop/rocomods/config"))
    .. "/AimFilter.txt"
-- 旧桌面位置回退读(不自动搬: 用户可能正开着编辑)
local FILTER_PATH_LEGACY = (((HAS_ENV and os.getenv("USERPROFILE")) or "C:/Users/WindH")
    .. "/Desktop/AimFilter.txt")
local FILTER = nil      -- nil=不过滤; {词条}=只锁名字含任一词条的精灵
local FILTER_SIG = nil  -- 文件内容签名, 没变不重解析
-- ===== v45: 拟真失误状态 (配置=AimFilter.txt第一行 miss=min-max) =====
local MISS_MIN, MISS_MAX = 10, 23  -- 百分比; MAX<=0=关闭
local MISS_VAL_SIG = nil          -- 失误率数值签名(只在数值变化时播报)
local MISS_STATE = nil            -- {until_n=NOW+90, miss=bool}: 本球失误窗口(禁homing)
local REL = setmetatable({}, { __mode = "k" }) -- buff→已过释放边沿(每球只掷一次骰)
local N_THROW, N_MISS = 0, 0      -- 会话统计
-- ===== v46: 自动丢球状态 (v47.3: 总开关=←, 进游戏默认关; autoon=1则启动即开) =====
local AUTO_ENABLED = false        -- 总开关; ←永远同时切自瞄+自动(v47.3, 不再耦合autoon)
local AUTO_MIN, AUTO_MAX = 0, 0   -- v47.18: 出手延迟毫秒(原秒, 用户指令改ms); MAX<=0=瞬发(默认)
local AUTO_SEEN = false           -- 本次解析是否见到auto行
local AUTO_SCHED = setmetatable({}, { __mode = "k" }) -- buff→release_at(NOW帧)
local MY_BALL = nil              -- v47.14: 自动流造的球实体(下一发前回收)
-- v50.1 球飞行探针(方案5): 记录一次发射后每帧球的真实位置/速度, 用来亲眼看清
--   "球在哪一帧、在什么高度、以什么入射角撞到水面、之后是被弹开还是继续下沉".
--   打水漂判定在球BP的C++侧, Lua改不了, 只能观测它的行为再对症.
local FLY_PROBE = nil            -- {t0, v0, frames, log, tgtZ, waterZ, ended}
-- v50.6: 官方流程入口(供自动发射复用) — OFFICIAL_ONTHROW 是原函数,
--   OFFICIAL_ABILITY 是最后一次 OnThrow 的 EndThrowAbility 实例(带 buff/caster).
local OFFICIAL_ONTHROW, OFFICIAL_ABILITY = nil, nil
local LAST_CATCH_RSP = nil       -- v47.17: 最近捕捉应答{code,at}(验证真成功/拒的判据)
local AUTO_LAST = -9999           -- 上次自动出手帧(全局冷却)
local AUTO_COOLDOWN = 90          -- 两球出手最小间隔帧数(v47.23起=纯gap换算, 无地板)
local AUTO_INSTANT_FRAMES = 3     -- 瞬发延迟帧数: 脱离OnBegin挂载栈(官方事件至少晚几帧)
-- v47: 全自动起手循环(玩家零按键)
local AUTO_STATE = 0              -- 0=待机 1=已起手等瞄准态 2=瞄准态在挂等释放 3=已派发等验证
local AUTO_RELEASE_AT = 0         -- STATE=2: 计划释放帧(起手确认/接管时定)
local AUTO_VERIFY_AT = 0          -- STATE=3: 验证截止帧(瞄准态该消失的时刻)
local AUTO_VERIFY_N = 0           -- STATE=3: 验证窗口延窗次数(无应答时, ≥3=无效)
-- v47.13(02:03日志: 释放以~0.35s间隔连发=COOLDOWN 90帧只挡了0.35s → tick帧率远超
--   60fps, 所有"秒→帧×60"换算全错): 实测帧率EMA, 冷却/间隔/验证窗全按真实fps折算
local FPS_EMA, FPS_NEXT_AT = 60, 0
local FPS_LAST_CLK = nil          -- v47.17: 上次os.clock采样(实测NOW推进速率用)
local AUTO_PENDING_UNTIL = 0      -- 起手确认截止帧(3秒内没见到瞄准态=失败)
local AUTO_GATE_UNTIL = nil       -- v49.5 真球类就绪门截止帧(nil=门未挂)
local REJ79_UID, REJ79_N = nil, 0 -- v49.5 50079连拒计数(同目标连续才计)
local BLACK79 = {}                -- v49.5 50079拉黑表: 目标uid → 拉黑截止帧
local AUTO_FAILS = 0              -- 连续起手失败数; 3次→自动关+提示
local AUTO_NEXT = 0               -- 下一次允许起手的帧(两球间隔节奏)
local AUTO_SCAN_AT = 0            -- 目标扫描节流(30帧一次)
local GAP_MIN, GAP_MAX = 3000, 5000 -- 两球间隔ms(默认3~5秒随机; gap=行可配, v47.23起不限值)
-- v47.6(用户指令): 日志归位 log 文件夹(与rocomods.log等同类, 底座建夹ROCO_LOG_DIR)
local LOG_PATH = (_G.ROCO_LOG_DIR
    or (((HAS_ENV and os.getenv("USERPROFILE")) or "C:/Users/WindH")
        .. "/Desktop/rocomods/log"))
    .. "/aim_auto.log"
local MOD_UNTIL = 0              -- 自动流窗口帧: 窗口内的投掷包标注[自动](手动对照用)
-- v47.2(用户): PageDown游戏不收录实测不触发 → 自动丢球并入←总开关;
-- AimFilter.txt "autoon=1"=进游戏自动丢球即开; 缺省=启动纯自瞄(←可随时开自动)
local AUTOON_CFG = false         -- 本轮解析见到的autoon值(缺行=false)
local AUTOON_APPLIED = false     -- 只在首次解析应用为AUTO_ENABLED初值(键=运行时权威)
-- v47.21(用户重定义配置模型): auto=与蓄力本就是同一件事(起手→出手那段等待时间
-- =蓄力时间), 两配置合并: charge=最小-最大(毫秒)=出手蓄力时间范围, 每球随机;
-- 蓄力档不再独立随机, 按实际蓄力时间推导(<500ms=0档,<1000ms=1档,≥1000ms=2档)
-- =包里的charge_stage与瞄准时长天然一致(官方手感); auto=行废弃(解析时静默忽略)
local CHARGE_SEEN = false        -- 本轮解析是否见到charge行(缺行=瞬发)
local AUTO_CHARGE_MS = 0         -- 本球采样到的蓄力时间ms(起手确认时定)
local AUTO_STAGE = 0             -- 本球蓄力档(由AUTO_CHARGE_MS推导, 0~2)
local AUTO_TARGET = nil          -- 本球目标(v47.21命中代触发用)
local AUTO_AIM_TARGET = nil      -- v50.28: 官方链路锁定目标(填 ThrowInfo.AutoAimNPC 用)
local AUTO_HIT_SENT = false      -- 本球已代触发StartCatchPet(防重复发514)
local AUTO_LAST_BALL_POS = nil   -- 本球上一帧球位置{x,y,z}(分段命中检测用)
local PROBE_AT = 0               -- v50.26探测: 官方起手后此帧号探测一次ThrowBuff是否存在
local USE_OFFICIAL_THROW = false -- v50.27重构: true=释放走官方松手(RemoveStatus瞄准态)
                                 -- 让官方 AbilityComponent 自动 CastAbility(END_THROW)发球
                                 -- (源码坐实: OnStatusChanged REMOVE→CastAbility END_THROW→OnThrow)
                                 -- false=走老的自造球发射链. 开关暂写死, 验证后定终版.
local AUTO_MISS_PTS = nil        -- 失误球偏移向量{x,y,z}(miss=roll命中时生成)
-- v49.8 真·瞬间档: 球速=距离/2帧级, 逐帧点位会穿隧(一帧飞过全部路程) →
-- 命中判定改"上一帧位置→当前位置"线段与目标点的最短距离(标准点到线段投影)
local function seg_hit_dist(ax, ay, az, bx, by, bz, px, py, pz)
  local dx, dy, dz = bx - ax, by - ay, bz - az
  local l2 = dx * dx + dy * dy + dz * dz
  local t = 0
  if l2 > 0 then
    t = ((px - ax) * dx + (py - ay) * dy + (pz - az) * dz) / l2
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
  end
  local ex, ey, ez = px - (ax + dx * t), py - (ay + dy * t), pz - (az + dz * t)
  return math.sqrt(ex * ex + ey * ey + ez * ez)
end
-- v48: 命中上限 + 自动清理污染精灵
local AUTO_HITS = 0              -- 累计命中球数(hit_stop计数; ←重启归零)
local HIT_STOP = 0               -- 命中N球自动停(0/缺行=不限)
local CLEAN_POLLUTED = true      -- 清理地上污染精灵(缺行=开; clean_polluted=0=关)
local CS = 0                     -- 清理子状态: 0待机 1选宠 2起手 3丢宠中(复用AUTO_STATE)
                                 -- 4等进战斗 5战斗攻击 6收尾
local CLEAN_MODE = false         -- 本球=清理球(丢宠进战斗)而非捕捉球
local CLEAN_NPC = nil            -- 清理目标(污染精灵实体)
local CLEAN_AT = 0               -- 清理步骤截止帧(等宠确认/等进战斗/战斗看门狗)
local CLEAN_KILLS = 0            -- 累计清理数(游戏会话累计)
local CLEAN_SESS_KILLS = 0       -- 本次网页开关会话的清理数(aim_set复位; 完成→自动关判据)
local CLEAN_DONE_AT = 0          -- 清理完成判定截止帧(>0=倒计时中; 清到目标/复位时清零)
local CLEAN_FINISHED = false     -- 清理收工闩(收工只停清理支线; 清到新污染宠重新武装)
local CLEAN_PAUSE_AT = 0         -- 清理支线暂停截止(无可用清理宠时暂停, 丢球主线继续)
local CLEAN_SCAN_AT = 0          -- 污染扫描节流(30帧)
local CS_BEAT_AT = 0             -- CS=5战斗内攻击节拍(每15帧打一次技能)
local CLEAN_FRD_AT = 0           -- 好友污染精灵log节流(10s, 避免每30帧刷屏)
local CLEAN_DIE_AT = 0           -- v50.35: CS=5全灭检测门(进战+10s起查, 2s一轮; 防初期team空假true)
local CLEAN_USED = {}            -- v48.6: 战败宠gid集合(出场战斗被打死→标记, 本轮跳过; ←重启清空)
local CLEAN_FAIL = {}            -- v48.8: 不可清理污染精灵集合(SubmitBattle被拒=疑似好友, 扫描永跳; ←重启清空)
-- v48.1(用户指令): 默认出战宠=迪莫家族(列表按此序找, 精确匹配优先)
-- v48.2(用户纠): 选宠=按123456(E只=切丢球模式), 123456选中的宠若是迪莫家族直接用
-- v48.6(用户指令): 罗隐优先于迪莫家族; 战败宠打CLEAN_USED标记, 本轮←重启前跳过
local CLEAN_PET_NAMES = { "罗隐", "迪莫", "圣草迪莫", "圣火迪莫", "圣水迪莫", "圣光迪莫" }

-- v49.2自然终局自动关: 清理完成/无宠停机/hit_stop达量时把 WebSwitches.txt aim 写 0 —
-- 既有30帧web轮询读到0即 aim_set(false) 整体复位, 网页按钮同步灭, 且杜绝
-- "内部停了但文件还=1 → 轮询重开 → 又停"的开/关循环(11-27用户实证)
local WSW_PATH = (((type(os) == "table" and type(os.getenv) == "function")
    and os.getenv("USERPROFILE")) or "C:/Users/WindH")
    .. "/Desktop/rocomods/config/WebSwitches.txt"
local function wsw_aim_off()
  pcall(function()
    local f = io.open(WSW_PATH, "r")
    local txt = ""
    if f then
      txt = f:read("*a") or ""
      f:close()
    end
    local out, got = {}, false
    for line in (txt .. "\n"):gmatch("([^\r\n]*)[\r\n]") do
      if line:match("^%s*aim%s*=") then
        out[#out + 1] = "aim=0"
        got = true
      elseif line ~= "" then
        out[#out + 1] = line
      end
    end
    if not got then
      out[#out + 1] = "aim=0"
    end
    local g = io.open(WSW_PATH, "w")
    if g then
      g:write(table.concat(out, "\r\n") .. "\r\n")
      g:close()
    end
  end)
end
-- (11-15: v49骰上限联动整体退役, 用户不要了; ChessSweep侧M.api同步撤)
-- v48.10: 改名只动petData.name, 种族原名恒在 base_conf_id→PETBASE_CONF.name
-- (官方Handbook/背包/ BP_NPCCharacter_C:492同款), 两个名字都查=改名宠照样认出
local function pet_all_names(p)
  local t = { type(p.name) == "string" and p.name or nil }
  pcall(function()
    local dcm = _G.DataConfigManager
    local c = dcm and dcm.GetPetbaseConf and dcm:GetPetbaseConf(p.base_conf_id)
    if c and type(c.name) == "string" then
      t[#t + 1] = c.name
    end
  end)
  return t
end
local function pet_name_hit(p, want, plain)
  for _, nm in ipairs(pet_all_names(p)) do
    if plain then
      if nm:find(want, 1, true) then
        return true
      end
    elseif nm == want then
      return true
    end
  end
  return false
end
local function clean_pet_is_default(pet)
  if type(pet) ~= "table" then
    return false
  end
  for _, want in ipairs(CLEAN_PET_NAMES) do
    if pet_name_hit(pet, want, false) then
      return true
    end
  end
  for _, want in ipairs(CLEAN_PET_NAMES) do
    if pet_name_hit(pet, want, true) then
      return true
    end
  end
  return false
end

-- v47.13 buff双路由查找已废(v47.14证明buff路线全死, 见文件头v47.14)

local function aim_log(msg)
  if not HAS_ENV or type(os) ~= "table" or type(io) ~= "table" then return end
  pcall(function()
    local f = io.open(LOG_PATH, "a")
    if f then
      f:write((os.date and os.date("%m-%d %H:%M:%S ") or ""), msg, "\n")
      f:close()
    end
  end)
end

-- v47.3: 起手循环静默门的节流日志(同原因10秒一条, 换原因立即记) — 卡点可见化
local GATE_LAST, GATE_AT = "", 0
local function gate_log(msg)
  if msg ~= GATE_LAST or NOW > GATE_AT + 600 then
    GATE_LAST, GATE_AT = msg, NOW
    aim_log(msg)
  end
end


-- v47.16: ←关/停机时的官方OnFinish等价解锁. v47.15的开关只清mod变量, 引擎侧
-- 瞄准态(WPST_AIMTHROWING+ChangeThrowAimStat(true)+准星+镜头钳制)全留着
-- =关掉后输入被锁UI点不动. 序列照抄ScenePlayerThrowBuff: 取消先按EndThrow
-- (:161)RefreshStatus(AST_END_THROW,成功=false)再摘状态, UI/镜头/移动按
-- OnFinish(:273-307)+RecoverView(:400).
local function auto_unlock_ui(reason)
  local okU, errU = pcall(function()
    local MM = _G.NRCModeManager or _G.NRCModuleManager
    local LP = MM and _G.PlayerModuleCmd
        and MM:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
    if not LP then return end
    pcall(function()
      local sc2 = LP.statusComponent
      local WID = _G.ProtoEnum.WorldPlayerStatusType.WPST_AIMTHROWING
      if sc2 and sc2.HasStatus and sc2:HasStatus(WID) then
        pcall(function()
          local cp = (sc2._statusParams and sc2._statusParams[WID])
              or _G.ProtoMessage:newPlayerStatusCustomParams()
          cp.throw_aim_param.aim_type = _G.ProtoEnum.AimSyncType.AST_END_THROW
          cp.throw_aim_param.is_throw_success = false
          sc2:RefreshStatus(WID, 1,
              _G.ProtoEnum.WPST_OpCode.WPST_OPCODE_REFRESH, cp)
        end)
        sc2:RemoveStatus(WID, _G.ProtoEnum.WPST_OpCode.WPST_OPCODE_REMOVE, 1)
      end
    end)
    pcall(function()
      local UM = MM:GetModule("MainUIModule")
      if UM and UM.DispatchEvent and _G.MainUIModuleEvent then
        UM:DispatchEvent(_G.MainUIModuleEvent.UI_SHOW_AIM_JOYSTICK, false)
      end
    end)
    pcall(function()
      MM:DoCmd(_G.MainUIModuleCmd.ShowFrontSight, false)
    end)
    pcall(function()
      local vo = LP.viewObj
      if vo and vo.BP_ALSComponent then
        vo.BP_ALSComponent:SetAimThrowState(false, nil, nil, false)
      end
    end)
    pcall(function()
      local ctrl = LP.GetUEController and LP:GetUEController()
      if ctrl then
        pcall(function()
          local pcm = ctrl.PlayerCameraManager
          if pcm then
            pcm.bOverRotator = false
            pcm.ViewPitchMin = -89.9
            pcm.ViewPitchMax = 89.9
            pcm.ViewYawMin = 0
            pcm.ViewYawMax = 359.999
          end
        end)
        if ctrl.ChangeThrowAimStat then ctrl:ChangeThrowAimStat(false) end
      end
    end)
    pcall(function()
      local mc = LP.movementComponent
      if mc and mc.SetIsMoving then mc:SetIsMoving(false, "Aim") end
    end)
    if MY_BALL and MY_BALL.viewObj then
      pcall(function()
        MM:DoCmd(_G.NPCModuleCmd.DeleteThrowPetBall, MY_BALL.viewObj)
      end)
      MY_BALL = nil
    end
  end)
  aim_log("UI解锁(" .. tostring(reason) .. "): "
      .. (okU and "完成" or "异常=" .. tostring(errU)))
end

local FILTER_DEFAULT = table.concat({
  "# 丢球自瞄配置 (第一行=失误率, 下面每行=筛选名字, #开头=注释)",
  "# miss=10-23 → 每球失误率在10%~23%间随机浮动(丢偏到空地, 拟真防检测)",
  "# miss=15 → 固定15%; miss=0 → 关闭失误",
  "# 自动丢球: 按←启动(进游戏默认全关); autoon=1=←启动时自动丢球跟着开(缺省=←纯自瞄);",
  "#   charge=800-1500 → 出手蓄力时间 范围毫秒(每球在该区间随机, 最小-最大);",
  "#     单值=固定蓄力; charge=0 或删行=瞬发(不蓄力);",
  "#     档位按蓄力时间自动推导: <0.5秒=0档, 0.5~1秒=1档, ≥1秒=2档(和真实蓄力一致);",
  "#   gap=3000-5000 → 球出手后到下一个球的间隔 范围毫秒(单值=固定, 缺省3000-5000,",
  "#     同时=两球出手最小间隔; 不限值, 但低于1000ms=服务器频控踢线风险自担);",
  "#   hit_stop=20 → 命中20球后自动丢球自动停(0/缺行=不限; ←重启后计数归零);",
  "#   clean_polluted=1 → 自动清理地上污染精灵(缺省=开, 0=关): 发现→自动切宠",
  "#     (按序找罗隐/迪莫/圣草迪莫/圣火迪莫/圣水迪莫/圣光迪莫, 改名宠按种族原名",
  "#     也能认出; 全不中→用123456当前选中宠兜底; 战败宠自动标记换下一只,",
  "#     ←重启清空标记)",
  "#     →丢宠到污染精灵身上进战斗→自动打最高伤技能打死→战完自动切回丢球;",
  "#   手上没拿球/拿的不是球会自动按E切到丢球模式(用官方记住的上次球)",
  "#   卡住原因看 log/aim_auto.log 起手待机行",
  "#   range=55 → 自瞄搜索范围 米(缺行=55; 网页配置抽屉-自瞄 tab 可改)",
  "# 名字区留空=不过滤全部可锁",
  "miss=10-23",
  "charge=800-1500",
  "range=55",
}, "\n")

local function parse_range(body)
  -- "10-23" / "15" → mn, mx; 非数字区间返回nil
  local a, b = body:match("^(%d+%.?%d*)%s*-%s*(%d+%.?%d*)$")
  if a then
    return tonumber(a), tonumber(b)
  end
  a = body:match("^(%d+%.?%d*)$")
  if a then
    local v = tonumber(a)
    return v, v
  end
  return nil
end

local function parse_miss_line(line)
  -- "miss=10-23" / "miss=15" / "miss=0" → mn, mx; 非该格式返回nil
  local body = line:match("^miss%s*=%s*(.+)$")
  if not body then
    return nil
  end
  return parse_range(body)
end

local function parse_auto_line(line)
  -- "auto=0.4-0.8" / "auto=0.5" / "auto=0" → 秒下限, 上限; 非该格式返回nil
  local body = line:match("^auto%s*=%s*(.+)$")
  if not body then
    return nil
  end
  return parse_range(body)
end

local function load_filter(api)
  local okf, f = pcall(io.open, FILTER_PATH, "r")
  if not okf or not f then
    okf, f = pcall(io.open, FILTER_PATH_LEGACY, "r")
  end
  if not okf or not f then
    -- v45(用户指令): 配置文件缺失 → 在config里重建默认(第一行miss=10-23+空筛选)
    local okw, w = pcall(io.open, FILTER_PATH, "w")
    if okw and w then
      w:write(FILTER_DEFAULT, "\n")
      w:close()
      FILTER, FILTER_SIG = nil, nil
      api.beacon("AIM 配置: 无AimFilter.txt → 已生成默认(第一行miss=10-23, 名字区空=全锁)")
      return
    end
    if FILTER then
      FILTER = nil
      api.beacon("AIM 筛选: 文件不存在 → 不过滤")
    end
    return
  end
  local txt = f:read("*a") or ""
  f:close()
  txt = txt:gsub("^\239\187\191", "") -- 去UTF-8 BOM(记事本默认带)
  if txt == FILTER_SIG then return end
  FILTER_SIG = txt
  local list = {}
  local mn, mx = nil, nil
  AUTO_SEEN = false
  AUTOON_CFG = false
  GAP_MIN, GAP_MAX = 3000, 5000 -- gap行删掉=回默认3~5秒(热重载语义与auto一致)
  RANGE = 5500                  -- range行删掉=回默认55米(同上)
  for line in txt:gmatch("[^\r\n]+") do
    line = line:gsub("^%s+", ""):gsub("%s+$", "")
    if #line > 0 and line:sub(1, 1) ~= "#" then
      local a, b = parse_miss_line(line)
      if a and not mn then
        mn, mx = a, b -- 第一处miss=行=失误率配置(约定写第一行)
      else
        local ca, cb = parse_auto_line(line)
        if ca and not AUTO_SEEN then
          -- v47.21: auto=废弃(与charge=同一事: 蓄力时间ms), 不再读取
          AUTO_SEEN = true
          api.beacon("AIM auto=行已废弃(就是蓄力时间), 请用 charge=最小-最大(毫秒)")
        elseif line:match("^autoon%s*=") then
          AUTOON_CFG = (line:match("^autoon%s*=%s*([01])%s*$") == "1")
        elseif line:match("^auto%s*=") then
          -- v47.21: auto=已废弃(与charge=本为同一事: 起手→出手等待=蓄力时间),
          -- 静默忽略防被当筛选名; 配置工具保存时自动删除该行
        elseif line:match("^gap%s*=") then
          -- v47.23(用户指令"丢球间隔也要取消"): 不夹任何值, 配多少用多少;
          -- 低于1000ms只是播风险警告不拦(频控踢线=服务器侧, 用户自决)
          local ga, gb = parse_range(line:match("^gap%s*=%s*(.+)$") or "")
          if ga then
            ga = math.max(0, ga)
            gb = math.max(0, gb)
            if gb < ga then
              ga, gb = gb, ga
            end
            GAP_MIN, GAP_MAX = ga, gb
            if GAP_MIN < 1000 then
              api.beacon(string.format(
                "AIM 丢球间隔: %g~%gms(gap=) — 低于1000ms, 服务器频控踢线风险自担",
                GAP_MIN, GAP_MAX))
            else
              api.beacon(string.format("AIM 丢球间隔: %g~%gms(gap=)",
                GAP_MIN, GAP_MAX))
            end
          end
        elseif line:match("^charge%s*=") then
          -- v47.21: charge=最小-最大(毫秒)=出手蓄力时间范围, 每球随机;
          -- 单值=固定; 0/缺行=瞬发. 档位按时间自动推导(不再独立随机):
          -- <500ms=0档, 500-999=1档, ≥1000=2档
          -- v47.23(用户指令"出手蓄力取消最小最大的限制"): 原夹0~10000ms取消
          CHARGE_SEEN = true
          local ca2, cb2 = parse_range(line:match("^charge%s*=%s*(.+)$") or "")
          if ca2 then
            ca2 = math.max(0, ca2)
            cb2 = math.max(0, cb2)
            if cb2 < ca2 then
              ca2, cb2 = cb2, ca2
            end
            AUTO_MIN, AUTO_MAX = ca2, cb2
            if ca2 <= 0 then
              api.beacon("AIM 出手蓄力: 瞬发(charge=0)")
            else
              api.beacon(string.format("AIM 出手蓄力: %g~%g毫秒随机(档位按时间推导)",
                AUTO_MIN, AUTO_MAX))
            end
          end
        elseif line:match("^hit_stop%s*=") then
          -- v48: 命中N球后自动丢球停(0/缺行=不限; ←重启计数归零)
          HIT_STOP = tonumber(line:match("^hit_stop%s*=%s*(%d+)")) or 0
          api.beacon(HIT_STOP > 0
              and ("AIM 命中上限: " .. HIT_STOP .. "球后自动停(hit_stop=)")
              or "AIM 命中上限: 不限(hit_stop=0)")
        elseif line:match("^range%s*=") then
          -- v49: 自瞄搜索范围(米); 缺行=55米(扫描/清污共用, 夹5~100米)
          local rv = tonumber(line:match("^range%s*=%s*([%d.]+)")) or 55
          rv = math.max(5, math.min(100, rv))
          RANGE = rv * 100
          api.beacon(string.format("AIM 自瞄范围: %g米(range=)", rv))
        elseif line:match("^dice_limit%s*=") or line:match("^dice_link%s*=") then
          -- 11-15骰联动退役: 两键读入即丢(残留行不再落进筛选名)
        elseif line:match("^clean_polluted%s*=") then
          -- v48: 自动清理地上污染精灵(缺行默认1=开; 0=关)
          CLEAN_POLLUTED = (line:match("^clean_polluted%s*=%s*([01])") ~= "0")
          api.beacon(CLEAN_POLLUTED and "AIM 清理污染精灵: 开(clean_polluted=)"
              or "AIM 清理污染精灵: 关(clean_polluted=0)")
        else
          for tok in line:gmatch("[^|]+") do
            tok = tok:gsub("^%s+", ""):gsub("%s+$", "")
            if #tok > 0 then
              list[#list + 1] = tok
            end
          end
        end
      end
    end
  end
  -- v45: 失误率(无miss行=保持现值, 初始默认10-23); 夹0~100并保证min<=max
  if mn then
    mn = math.max(0, math.min(100, mn))
    mx = math.max(0, math.min(100, mx))
    if mx < mn then
      mn, mx = mx, mn
    end
    local sig = mn .. "-" .. mx
    if sig ~= MISS_VAL_SIG then
      MISS_VAL_SIG = sig
      MISS_MIN, MISS_MAX = mn, mx
      if MISS_MAX <= 0 then
        api.beacon("AIM 失误率: 已关闭(miss=0)")
      else
        api.beacon(string.format("AIM 失误率: 每球%g%%~%g%%随机浮动(AimFilter.txt第一行)",
          MISS_MIN, MISS_MAX))
      end
    end
  end
  -- v47: 开关=←(autoon=1时含自动). v47.21: charge=唯一蓄力配置(缺行=瞬发);
  -- auto=行已废弃(与charge同一事, 上面见到只播报废弃)
  if not CHARGE_SEEN then
    AUTO_MIN, AUTO_MAX = 0, 0
  end
  if not AUTOON_APPLIED then
    AUTOON_APPLIED = true
    aim_log("init: autoon=" .. (AUTOON_CFG
        and "1(按←启动时自动丢球跟着开)" or "0(←只开自瞄, 丢球纯手动)"))
  end
  if #list == 0 then
    FILTER = nil
    api.beacon("AIM 筛选: 无词条 → 不过滤(全部可锁)")
  else
    FILTER = list
    api.beacon(string.format("AIM 筛选: 只锁%d种 → %s",
      #list, table.concat(list, " | ")))
  end
end

local function filter_pass(npc)
  if not FILTER then return true end
  local ok, nm = pcall(function()
    local sd = npc.serverData
    return (sd.base and sd.base.name) or (sd.npc_base and sd.npc_base.name)
  end)
  if not ok or type(nm) ~= "string" then return false end
  for _, tok in ipairs(FILTER) do
    if nm:find(tok, 1, true) then return true end
  end
  return false
end

-- v33: 噩梦过滤提取成公共函数 — v27起scan内联过滤从不调is_wild,
-- v29-v31的噩梦过滤全在死代码里(实锤: 日志AIM目标数据mt=4+ELITE=true仍被锁).
local NM_FIRST = false
local NM_DIAG = nil
local EX_FIRST = false -- v49.7 伪装豁免首例信标(每进程一次, 运行时验证用)
local AIM_FLAG_ENUM_DUMPED = false -- v50.16 禁用flag枚举dump幂等(每进程一次)
-- v35: 廉价检查优先(mt/bs/伪装=纯表读), C++ IsLogicStatus放最后且结果缓存120帧
-- (v34每只NPC×4次pcall(IsLogicStatus)×每次出手2次scan → 出手流程卡超时=球卡手).
local NM_CACHE = setmetatable({}, { __mode = "k" })
local function is_nightmare(npc)
  local c = NM_CACHE[npc]
  if c and NOW - c[1] < 120 then
    return c[2]
  end
  local r_mt, r_st, r_bs, r_mimic = false, false, false, false
  local mt, bs = 0, nil
  local sd = npc.serverData
  if type(sd) == "table" and type(sd.npc_base) == "table" then
    mt = sd.npc_base.mutation_type or 0
    if mt ~= 0 and (mt % 256) & (4 + 32 + 128) ~= 0 then
      r_mt = true
    end
  end
  local cfg = npc.config
  -- v41: shining_mimic_target全NPC默认0, Lua中0为真值 → 必须排除0
  -- (v40日志实锤: 强尼 mt=0 bs=0 伪装=true → 所有野怪被误判伪装怪)
  if type(cfg) == "table" and cfg.shining_mimic_target
      and cfg.shining_mimic_target ~= 0 then
    r_mimic = true
  end
  local aic = npc.AIComponent
  if aic then
    local okbs
    okbs, bs = pcall(function() return aic.battleState end)
    if okbs and (bs == 24 or bs == 28) then
      r_bs = true
    end
  end
  local hit = r_mt or r_bs or r_mimic
  NM_CACHE[npc] = { NOW, hit }
  if hit and not NM_FIRST then
    NM_FIRST = true
    NM_DIAG = string.format("mt=%d(变异=%s) bs=%s(BS=%s) 伪装=%s",
      mt, tostring(r_mt), tostring(bs), tostring(r_bs), tostring(r_mimic))
  end
  return hit
end

-- v48.5(用户): 共享世界污染精灵可能是好友的=打不了(等好友来清) — 官方归属判别式
-- (ThrowSessionManager:117/127/136同款): serverData.base.owner_id vs 本地UIN
-- (PlayerModuleCmd.GET_LOCAL_UIN, ThrowSessionManager:15同款); owner_id nil/0=
-- 官方兜底归本地(GetBallMapByNpc:121/DeleteThrowNPC:53同款)=自己的.
-- 返回 is_friend, owner_id(后者落日志做运行时验证: 服务器对污染精灵是否真填owner)
local function nightmare_owner_friend(npc)
  local okF, isfr, oid = pcall(function()
    local sd = npc.serverData
    local oid2 = sd and sd.base and sd.base.owner_id
    if not oid2 or oid2 == 0 then
      return false, oid2
    end
    local mine = _G.NRCModuleManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_UIN)
    return oid2 ~= mine, oid2
  end)
  if not okF then
    return false, nil
  end
  return isfr, oid
end

local function is_wild(npc)
  if not npc or npc.isDestroy or not npc.viewObj then
    return false
  end
  if busy_has(npc) then return false end -- 捕捉结算中(摇球/收精灵动画)
  -- 官方判别式(BP_NPCCharacter_C:149同款): npc_base存在 + IsPet()为真
  -- (v26实证: base_conf_id非proto字段恒nil, height亦不可靠 → 83个NPC零命中)
  -- v28: 删ThrowSession/DisappearSkillPath检查 — 日志实证npc.ThrowSession对几乎所有NPC
  --   恒非nil(UE对象引用残留, 官方都再查IsRecycling/IsDestroyed才敢信), 且v23已实证该标记
  --   对结算排除无效(在球上不在精灵上); 结算排除全权交给BUSY(CatchPetComponent挂钩).
  --   球npc天然排除(无npc_base+IsPet false).
  -- v29(用户指令): 避开大世界噩梦精灵 — 噩梦=混乱高位档(BattleConst.
  --   MonsterIsNightmareValueToMutationDiffType: 4/32/128位) + 伪装怪
  --   (config.shining_mimic_target非空, 紫陨石同款炫彩伪装=假炫彩真噩梦).
  local sd = npc.serverData
  if not sd or not sd.npc_base then
    return false
  end
  if is_nightmare(npc) then
    return false
  end
  local okpet, ispet = pcall(function() return npc:IsPet() end)
  return okpet and ispet == true
end

-- v47.19: 战斗中的精灵(别人正在打, 视野内可见)不可捕(官方CheckCanCatch
-- SALS_FIGHTING→CRT_REJECT_STATUS_MUTEX), 锁定必须同样跳过 — 否则反复锁同一只
-- + CheckCanCatch连拒死循环(v47.16日志02:33 type=7三连实证)
local function scan_is_fighting(npc)
  local okf, f = pcall(function()
    return npc.IsLogicStatus ~= nil and _G.ProtoEnum ~= nil
        and _G.ProtoEnum.SpaceActorLogicStatus ~= nil
        and npc:IsLogicStatus(_G.ProtoEnum.SpaceActorLogicStatus.SALS_FIGHTING)
  end)
  return okf == true and f == true
end

-- v49.5 真球类就绪判据(GetBallClass内部同款: BallRes[id]存在且:Get()返回
-- 已加载的UClass=真球类; nil=还在异步加载或从未预热)
local function ball_class_ready(item_id)
  local ok, m = pcall(function()
    return _G.NRCModuleManager:GetModule("NPCModule")
  end)
  if not ok or not m or not m.BallRes then
    return false
  end
  local res = m.BallRes[item_id]
  if not res then
    return false
  end
  local okG, cls = pcall(function() return res:Get() end)
  return okG and cls ~= nil
end

-- v49.5 预热=CreateAllBall命令(官方BagModuleData:PreLoadAllBallRes同款;
-- 冷=GetBallClass只起StartLoad不造实体, 热=纯表查询零开销)
local function warm_ball_class(item_id)
  if not item_id or ball_class_ready(item_id) then
    return
  end
  pcall(function()
    _G.NRCModuleManager:DoCmd(_G.NPCModuleCmd.CreateAllBall, item_id)
  end)
end

-- v49.5 选球逻辑静默版(与释放块逐字同源: 选中gid→真背包道具→数量0/没选=
-- 兜底可投列表第一颗), 释放门用它保证预热的就是将丢的那颗. CLEAN_MODE(宠球)
-- 不走这里(调用侧已豁免).
local function aim_selected_ball()
  local ok, item = pcall(function()
    local pdm = _G.DataModelMgr and _G.DataModelMgr.PlayerDataModel
    local ti = pdm and pdm.GetThrowItemInfo and pdm:GetThrowItemInfo()
    local sel = ti and ti.cur_selected_throw_item
    local gid = sel and sel.cur_selected_gid
    if sel and sel.cur_selected_throw_type == 1
        and type(gid) == "number" and gid >= 0 then
      local it = _G.NRCModuleManager:DoCmd(
          _G.BagModuleCmd.GetBagItemByGid, gid)
      if it and (it.num or 0) > 0 then
        return it
      end
    end
    local bm = _G.NRCModuleManager:GetModule("BagModule")
    local blist = bm and bm.data and bm.data.GetPlayerThrowBallList
        and bm.data:GetPlayerThrowBallList()
    return blist and blist[1] or nil
  end)
  return ok and item or nil
end

-- v49.7 手上球的破隐allow表(ball_wh_mimic→set), 按球id缓存(切球才重算).
-- 官方判据(CheckCanCatchPet:424同款): ban表含hideType且allow不含=拒;
-- allow含=放行. GetBallAct(id, true)=官方同款取法(ThrowSession:904同).
local AIM_WH_ALLOW = { id = false, set = nil }
local AIM_LAST_GID = nil         -- v50.35: 最近起手的选中球gid(球尽停机判据; aim_set/停机清空)
local function aim_wh_allow_set()
  local it = aim_selected_ball()
  local iid = it and it.id or nil
  if AIM_WH_ALLOW.id == iid then
    return AIM_WH_ALLOW.set
  end
  local set = nil
  if iid then
    pcall(function()
      local act = _G.DataConfigManager:GetBallAct(iid, true)
      local lst = act and act.ball_wh_mimic
      if type(lst) == "table" then
        set = {}
        for _, v in ipairs(lst) do
          set[v] = true
        end
      end
    end)
  end
  AIM_WH_ALLOW.id = iid
  AIM_WH_ALLOW.set = set
  return set
end

-- v49.7 伪装宠豁免判据(120帧缓存, NM_CACHE同款): 返回 mimicOnly, hiddenType,
-- hiddenNow. mimicOnly=真噩梦变异位(mt%256&{4,32,128})与战斗态(24/28)全清,
-- 命中仅来自伪装配置 — 这种才可被球豁免(其余=服务器侧另有门, 锁了也白锁).
-- HiddenComponent:IsHidden()+hiddenType 官方同款(CheckCanCatchPet:410-412).
local MIMIC_CACHE = setmetatable({}, { __mode = "k" })
local function mimic_probe(npc)
  local c = MIMIC_CACHE[npc]
  if c and NOW - c[1] < 120 then
    return c[2], c[3], c[4]
  end
  local mimicOnly, hid, hiddenNow = false, nil, false
  pcall(function()
    local sd = npc.serverData
    local mt = (sd and sd.npc_base and sd.npc_base.mutation_type) or 0
    if mt ~= 0 and (mt % 256) & (4 + 32 + 128) ~= 0 then
      return -- 真噩梦变异位: 服务器另拒, 不豁免
    end
    local aic = npc.AIComponent
    local okbs, bs = pcall(function()
      return aic and aic.battleState or nil
    end)
    if okbs and (bs == 24 or bs == 28) then
      return -- 战斗态: 不豁免
    end
    local cfg = npc.config
    if not (type(cfg) == "table" and cfg.shining_mimic_target
        and cfg.shining_mimic_target ~= 0) then
      return -- is_nightmare命中来自别处(理论到不了这)
    end
    mimicOnly = true
    local hc = npc.HiddenComponent
    if hc then
      local okh, ish, ht = pcall(function()
        return hc:IsHidden(), hc.hiddenType
      end)
      if okh then
        hiddenNow = ish == true
        hid = ht
      end
    end
  end)
  MIMIC_CACHE[npc] = { NOW, mimicOnly, hid, hiddenNow }
  return mimicOnly, hid, hiddenNow
end

local function scan(api, from)
  local ok, npcs = pcall(function()
    return _G.NRCModuleManager:DoCmd(_G.NPCModuleCmd.GetAllNPC)
  end)
  if not ok or type(npcs) ~= "table" then
    return nil, nil
  end
  local best, bestd = nil, RANGE * RANGE
  local D = { n = 0, destroyed = 0, noview = 0, busy = 0, nobase = 0,
              filtered = 0, nopet = 0, nopos = 0 }
  for _, npc in pairs(npcs) do
    D.n = D.n + 1
    if type(npc) ~= "table" then
      D.noview = D.noview + 1
    else
      if npc.isDestroy then
        D.destroyed = D.destroyed + 1
      elseif not npc.viewObj then
        D.noview = D.noview + 1
      elseif busy_has(npc) then
        D.busy = D.busy + 1
      elseif scan_is_fighting(npc) then
        D.busy = D.busy + 1
      elseif not npc.serverData or not npc.serverData.npc_base then
        D.nobase = D.nobase + 1
      elseif not filter_pass(npc) then
        D.filtered = D.filtered + 1
      else
        local oknm2, isnm2 = pcall(is_nightmare, npc)
        local okex, exhid = false, nil
        if oknm2 and isnm2 and not CLEAN_MODE then
          local mo, hid, hnow = mimic_probe(npc)
          if mo then
            if not hnow then
              okex = true -- v49.7: 未隐身=官方无隐藏门(CheckCanCatchPet:411)
            else
              local wset = aim_wh_allow_set()
              if hid ~= nil and wset ~= nil and wset[hid] == true then
                okex = true -- 手上球ball_wh_mimic含其hiddenType=官方放行
                exhid = hid
              end
            end
          end
          if okex and not EX_FIRST then
            EX_FIRST = true
            local okn4, nm4 = pcall(function()
              return (npc.serverData.base and npc.serverData.base.name)
                  or (npc.serverData.npc_base and npc.serverData.npc_base.name) or "?"
            end)
            api.beacon("AIM 伪装豁免首例: " .. tostring(okn4 and nm4 or "?")
                .. " hid=" .. tostring(exhid))
          end
        end
        if not oknm2 or (isnm2 and not okex) then
          D.busy = D.busy + 1
          if NM_DIAG then
            local oknm3, nm2 = pcall(function()
              return (npc.serverData.base and npc.serverData.base.name)
                  or (npc.serverData.npc_base and npc.serverData.npc_base.name) or "?"
            end)
            api.beacon("AIM 噩梦首例: " .. tostring(oknm3 and nm2 or "?") .. " " .. NM_DIAG)
            NM_DIAG = nil
          end
        else
          local okpet, ispet = pcall(function() return npc:IsPet() end)
        if not (okpet and ispet == true) then
          D.nopet = D.nopet + 1
        else
          local okp, p = pcall(function() return npc:GetActorLocation() end)
          if okp and p then
            local dx, dy = p.X - from.X, p.Y - from.Y -- v49.1: 水平距离(与网页地图圈同口径; 3D距离被地形高差吃半径)
            local d = dx * dx + dy * dy
            if d < bestd then
              bestd = d
              best = npc
            end
          else
            D.nopos = D.nopos + 1
          end
        end
      end
    end
    end
  end
  return best, D
end

local function local_player_pos()
  local lp
  pcall(function() lp = _G.NRCModeManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER) end)
  if not (lp and lp.GetActorLocation) then
    pcall(function() lp = _G.NRCModuleManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER) end)
  end
  local ok, pos = pcall(function() return lp:GetActorLocation() end)
  return ok and pos or nil
end

-- 包裹一代SceneUtils表(幂等, 标记挡重复); 每一代新表都要包
local function wrap_su(api, SU)
  if type(SU) ~= "table" or type(SU.QueryNPCInRange) ~= "function" then
    return false
  end
  if SU.__roco_aim_su then return true end
  SU.__roco_aim_su = true
  SU.GetAutoHoming = function()
    GH_CALLS = GH_CALLS + 1
    -- v38: 整体防抛错 — 若蓄力阶段C++调本包装且任何子步骤抛错, 官方出手状态机可能
    -- 卡死(球卡手, 日志实证本地出手从不达OnThrow). 错误时返回false=官方默认行为.
    local ok, res = pcall(function()
      if not ENABLED then
        api.beacon("AIM skip: 已按←关闭")
        return false
      end
      -- v45: 本球已判定拟真失误 → 不homing, 走官方弹道分支(方向已在ThrowBuff里偏转)
      if MISS_STATE then
        if NOW < MISS_STATE.until_n then
          if MISS_STATE.miss then
            return false
          end
        else
          MISS_STATE = nil
        end
      end
      -- 无目标必须返回false: 官方寻的分支找不到目标时不设初速度, 球会原地坠落
      local pos = local_player_pos()
      if not pos then
        api.beacon("AIM skip: 取不到玩家位置")
        return false
      end
      local t, D = scan(api, pos)
      if not t then
        api.beacon(string.format(
          "AIM skip: 无可锁(n=%d,销毁=%d,无view=%d,结算中=%d,无npc_base=%d,筛选掉=%d,非宠=%d,无坐标=%d)",
          D.n, D.destroyed, D.noview, D.busy, D.nobase, D.filtered, D.nopet, D.nopos))
        return false
      end
      return true
    end)
    if not ok then
      api.beacon("AIM ERR GetAutoHoming: " .. tostring(res), true)
      return false
    end
    return res
  end
  SU.QueryNPCInRange = function(loc)
    if not ENABLED or not loc then
      return nil
    end
    local t = scan(api, loc)
    if not t then
      return nil
    end
    local okn, nm = pcall(function()
      return (t.serverData.base and t.serverData.base.name)
          or (t.serverData.npc_base and t.serverData.npc_base.name) or "?"
    end)
    local tp = t:GetActorLocation()
    local dist = math.sqrt((tp.X - loc.X) ^ 2 + (tp.Y - loc.Y) ^ 2) -- v49.1: 水平距离
    api.beacon(string.format("AIM lock: %s dist=%.0f", tostring(okn and nm or "?"), dist))
    -- v32诊断: 锁定目标dump完整标记(一次/npc) — 找噩梦污染精灵的真标记
    if not t.__roco_aim_dump then
      t.__roco_aim_dump = true
      local sd = t.serverData
      local nb = sd and sd.npc_base
      local mt = type(nb) == "table" and nb.mutation_type or 0
      local bs = nil
      pcall(function() bs = t.AIComponent and t.AIComponent.battleState end)
      local st = {}
      pcall(function()
        local LS = _G.ProtoEnum.SpaceActorLogicStatus
        for _, k in ipairs({ "SALS_NIGHTMARE_BOSS", "SALS_NIGHTMARE_ELITE",
            "SALS_NIGHTMARE_KEEP", "SALS_NIGHTMARE_OVERRIDE_AI", "SALS_GHOST_ACTIVE" }) do
          local v = LS[k]
          if v then
            local okst, r = pcall(function() return t:IsLogicStatus(v) end)
            st[#st + 1] = k .. "=" .. tostring(okst and r)
          end
        end
      end)
      local cfg = t.config
      local ck = {}
      if type(cfg) == "table" then
        for k in pairs(cfg) do
          ck[#ck + 1] = tostring(k)
        end
        table.sort(ck)
      end
      api.beacon(string.format("AIM 目标数据: %s mt=%d battleState=%s 状态[%s] cfg_id=%s cfg:[%s]",
        tostring(okn and nm or "?"), mt, tostring(bs), table.concat(st, ","),
        tostring(cfg and cfg.id), table.concat(ck, ",")))
    end
    return t.viewObj
  end
  api.beacon("AimAssist bound: 已接管SceneUtils.GetAutoHoming/QueryNPCInRange", true)
  return true
end

local function hook_catchcls(api)
  local beacon = api.beacon
  local ok, cls = pcall(function()
    return require("NewRoco.Modules.Core.Scene.Component.Interaction.CatchPetComponent")
  end)
  if not ok or type(cls) ~= "table" or type(cls.StartCatchPetInner) ~= "function" then
    return false
  end
  if cls.__roco_aim then return true end -- 已挂钩(幂等)
  cls.__roco_aim = true

  local origInner = cls.StartCatchPetInner
  cls.StartCatchPetInner = function(self, CatchTarget, AllCatchTargets)
    local a, b, c = origInner(self, CatchTarget, AllCatchTargets)
    busy_mark(CatchTarget)
    if type(AllCatchTargets) == "table" then
      for _, t in ipairs(AllCatchTargets) do busy_mark(t) end
    end
    beacon("AIM busy+: 精灵进入捕捉结算(锁定排除生效中)")
    return a, b, c
  end

  -- 结算动画收尾(成功=精灵收走/失败=挣脱): 清除
  local origFin = cls.OnCatchFinished
  cls.OnCatchFinished = function(self, SkillObj, CatchTarget)
    busy_clear(CatchTarget)
    beacon("AIM busy-: 捕捉结算结束(可重新锁定)")
    return origFin(self, SkillObj, CatchTarget)
  end

  -- 球/会话异常提前回收: 清除
  local origEr = cls.EarlyReturn
  cls.EarlyReturn = function(self, Session, CatchTarget)
    busy_clear(CatchTarget)
    beacon("AIM busy-: 球提前回收")
    return origEr(self, Session, CatchTarget)
  end

  -- 服务器应答: 成功路径官方置AllCatchTargets=nil(结算动画继续, 不清);
  -- 失败路径(ret_code≠0)官方不清AllCatchTargets且精灵已释放 → 补清.
  -- v47.17: 应答码落LAST_CATCH_RSP(验证判据)+日志(IsCatching=真成功假象:
  -- StartCatchPetInner无条件缓存Session, 服务器拒了它也是true)
  local origRsp = cls.OnCatchRsp
  cls.OnCatchRsp = function(self, rsp)
    local code = rsp and rsp.ret_info and rsp.ret_info.ret_code or "?"
    LAST_CATCH_RSP = { code = code, at = NOW }
    aim_log("捕捉应答: ret_code=" .. tostring(code))
    local targets = self.AllCatchTargets
    local r = origRsp(self, rsp)
    if targets ~= nil and self.AllCatchTargets == targets then
      for _, t in ipairs(targets) do busy_clear(t) end
      busy_clear(self.CurrentCatchPet)
      beacon("AIM busy-: 服务器应答补清(挣脱/失败)")
    end
    return r
  end

  beacon("AimAssist: CatchPetComponent已挂钩(结算精灵BUSY跟踪)", true)
  return true
end

-- 出手探针: 包EndThrowAbility.OnThrow, 对比出手前后GetAutoHoming包装被调次数.
-- 差值=0 → 出手代码手上的SceneUtils表不是我们包过的那代(诊断用, 下次换注入点).
local function hook_throwcls(api, cls)
  if type(cls) ~= "table" or type(cls.OnThrow) ~= "function" then
    return false
  end
  if cls.__roco_aim then return true end
  cls.__roco_aim = true
  local beacon = api.beacon
  local orig = cls.OnThrow
  -- v50.6: 把官方 OnThrow 原始函数和最近一次的 ability 实例暴露出来.
  --   目的: 让 mod 的自动发射直接走官方完整流程(UpdateDirection→Detach→WithoutHit
  --   传送→CalculateVelocity→SetActive→OnThrowStart), 而不是自己拼一套.
  --   日志实证: 自动丢从未出现 "飞行#N 开始(OnThrow钩子)" 这行 —— 说明它压根没走
  --   官方 OnThrow; 而手动丢走完整流程所以正常. 球有速度(3400)却位置几乎不动,
  --   正是"缺了 UpdateDirection 等步骤"的典型症状.
  OFFICIAL_ONTHROW = orig
  cls.OnThrow = function(self, ...)
    OFFICIAL_ABILITY = self
    local before = GH_CALLS
    local isLocal = nil
    pcall(function() isLocal = self.caster and self.caster.isLocal end)
    local hasBuff = self.buff ~= nil
    -- v50.4 全量追踪: 必须在 orig() **之前**抓球引用 —— 官方 EndThrowAbility:261
    --   在函数末尾把 self.ballNPC 置 nil, 之后再取就取不到了. 这里先抓住 viewObj.
    local preBallVo = nil
    pcall(function()
      local bn = self.ballNPC
      if not bn then
        local bl = self.buff and self.buff.SkillInfo
            and self.buff.SkillInfo.BallLua
        bn = bl and bl.viewObj or nil
      end
      preBallVo = bn
    end)
    orig(self, ...)
    -- OnThrow 是手动丢和自动丢的**唯一**统一出口 —— 手动走输入事件→EndThrow→OnThrow,
    --   自动走 SendEvent 同一条链. 在这里启动探针, 两种来源都能留轨迹, 才能直接对比
    --   "同样的球、同样的速度, 为什么手动能抓、自动抓不到".
    pcall(function()
      if preBallVo then
        pcall(function()
          if not _G.UE.UObject.IsValid(preBallVo) then preBallVo = nil end
        end)
      end
      if preBallVo then
        -- MOD_UNTIL 窗口内=mod 自动派发, 否则=玩家手动丢(见发包标注逻辑)
        local isAuto = (MOD_UNTIL and NOW <= MOD_UNTIL) and true or false
        FLY_PROBE = { id = (FLY_PROBE and FLY_PROBE.id or 0) + 1,
                      frames = 0, tgtZ = 0, ended = false, vo = preBallVo,
                      src = isAuto and "自动" or "手动" }
        aim_log(string.format("飞行#%d 开始(OnThrow钩子/%s)",
            FLY_PROBE.id, FLY_PROBE.src))
      end
    end)
    beacon(string.format("AIM throw: GetAutoHoming被调%d次 (isLocal=%s buff=%s)",
      GH_CALLS - before, tostring(isLocal), tostring(hasBuff)))
  end
  beacon("AimAssist: EndThrowAbility已挂钩(出手探针)", true)
  return true
end

local function try_hook_throw(api)
  local ok, cls = pcall(function()
    return package.loaded["NewRoco.Modules.Core.Scene.Component.Ability.ThrowAbility.EndThrowAbility"]
  end)
  if ok and type(cls) == "table" then
    hook_throwcls(api, cls)
  end
end

-- v43: 官方软锁筛选化 — ScenePlayerThrowBuff:UpdateDirection在读到
-- ThrowInfo.AutoAimNPC(官方TopK最近精灵,与homing筛选无关)且快速丢球时,
-- 把出球方向直接指向它. FILTER激活时若软锁目标不在筛选内→置nil走准星方向.
local function hook_throwbuff(api, cls)
  if type(cls) ~= "table" or type(cls.UpdateDirection) ~= "function" then
    return false
  end
  if cls.__roco_aim then return true end
  cls.__roco_aim = true
  local beacon = api.beacon
  -- v46.2: 自动丢球 — 包OnBegin只排计划(绝不在挂载栈内同步EndThrow, v46.1球黏手
  -- 教训): 瞬发=3帧后, auto=秒数=随机延迟. 真正出手统一在tick里过冷却+状态校验后
  -- 走官方ON_END_THROW事件派发(玩家冷却内自己松手=手动丢, 计划作废).
  -- v47: 排程前提=总开关AUTO_ENABLED(PageDown)已开; 关=纯手动(自动出手全停).
  local origBegin = cls.OnBegin
  cls.OnBegin = function(self, owner, SkillInfo)
    -- v50.4: 抓住官方投掷 buff 实例(ScenePlayerThrowBuff). 有了它就能直接调官方
    --   CalculateVelocity() —— 用户实证"手动丢也是几乎瞬到且正常入水", 说明官方
    --   速度本身就够快, mod 自己另算一套速度是错的方向.
    LAST_THROW_BUFF = self
    origBegin(self, owner, SkillInfo)
    -- v50.9 修复(用户报"自动丢球飞出去不到1米就回手", 与手动丢正常对照): 关闭
    --   AUTO_SCHED 排程 → SendEvent(ON_END_THROW) 这条老释放链. 它和 aiming 分支
    --   (v47.14 的"自造球+StartCatchPet")并存, 导致官方 OnThrow 额外发射一颗
    --   速度快方向错的球(日志"飞行#N[自动]"速度失控涨到8万+), 与 mod 自己造的球
    --   冲突 → 两球互扰被回收 = 用户看到的"不到1米就回手".
    --   日志实证: "飞行#N[自动(mod起手)]" 是 mod 球, "飞行#N[自动]" 是官方球,
    --   同一时刻两颗并存. 修: 停止填充 AUTO_SCHED, 释放只走 aiming 分支.
    if false then
    pcall(function()
      local isl = owner ~= nil and owner.isLocal == true
      if isl and AUTO_ENABLED and SkillInfo and SkillInfo.ThrowInfo
          and SkillInfo.ThrowInfo.ThrowItemType ~= -1 and not self.LocalMode then
        local delay = AUTO_INSTANT_FRAMES
        if AUTO_MAX > 0 then
          delay = math.floor(
              (AUTO_MIN + math.random() * (AUTO_MAX - AUTO_MIN)) / 1000 * FPS_EMA)
        end
        AUTO_SCHED[self] = NOW + delay
        aim_log("排程: OnBegin " .. delay .. "帧后释放(ItemType="
            .. tostring(SkillInfo.ThrowInfo.ThrowItemType) .. ")")
      elseif AUTO_ENABLED then
        -- v47.11: isl=false也记(01:43实测静默; isLocal原值落日志定真伪)
        gate_log("排程跳过: isLocal=" .. tostring(owner and owner.isLocal)
            .. "(owner类型=" .. type(owner) .. ") ThrowInfo="
            .. tostring(SkillInfo ~= nil and SkillInfo.ThrowInfo ~= nil)
            .. " ItemType=" .. tostring(SkillInfo and SkillInfo.ThrowInfo
                and SkillInfo.ThrowInfo.ThrowItemType)
            .. " LocalMode=" .. tostring(self.LocalMode))
      end
    end)
    end -- v50.9: if false then (关闭 AUTO_SCHED 老释放链)
  end
  -- v45: 出手释放(inThrow false→true边沿)时掷一次骰并算好偏转; EndThrow:176与
  -- OnThrow:235两次UpdateDirection复用同一次 → 服务器throw_velocity与本地球速
  -- 都用偏转后的Direction/AngleOffset, 两端一致. 几何pcall失败=按命中处理(绝不
  -- 破坏出手流程, v38球卡手教训).
  local function miss_roll(self)
    N_THROW = N_THROW + 1
    local m = { miss = false }
    if MISS_MAX > 0 then
      local pos = local_player_pos()
      local t = pos and scan(api, pos) or nil
      if t then
        local rate = (MISS_MIN + math.random() * (MISS_MAX - MISS_MIN)) / 100
        if math.random() < rate then
          pcall(function()
            local tp = t.viewObj and t.viewObj:Abs_K2_GetActorLocation()
            if not tp then
              tp = t:GetActorLocation()
            end
            local sp = self:GetStartPos()
            local ang = math.random() * 2 * math.pi
            local r = 250 + math.random() * 350 -- 2.5~6m: 明显丢偏但不离谱
            local tgt = UE4.FVector(tp.X + math.cos(ang) * r,
                tp.Y + math.sin(ang) * r, tp.Z)
            local dx, dy, dz = tgt.X - sp.X, tgt.Y - sp.Y, tgt.Z - sp.Z
            local L = math.sqrt(dx * dx + dy * dy + dz * dz)
            if L > 1 then
              m.miss = true
              m.dir = UE4.FVector(dx / L, dy / L, dz / L)
              m.ao = -(L - 300) / 500 -- 官方锁靶距离补偿同款(UpdateDirection:436)
              m.off = r
            end
          end)
        end
      end
    end
    self.__roco_miss = m
    MISS_STATE = { until_n = NOW + 90, miss = m.miss }
    if m.miss then
      N_MISS = N_MISS + 1
      beacon(string.format("AIM 拟真失误: 球偏%.1fm落空地 (会话失误%d/出手%d)",
        (m.off or 0) / 100, N_MISS, N_THROW))
    end
  end
  local orig = cls.UpdateDirection
  cls.UpdateDirection = function(self)
    local ti = self.SkillInfo and self.SkillInfo.ThrowInfo
    local npc = ti and ti.AutoAimNPC
    if ENABLED and npc ~= nil and FILTER ~= nil and not filter_pass(npc) then
      ti.AutoAimNPC = nil
      self.LockedTarget = nil -- OnBegin:51的同步副本(无其他读者,一并清)
      if not self.__roco_aim_sup then
        self.__roco_aim_sup = true
        local okn, nm = pcall(function()
          local sd = npc.serverData
          return (sd.base and sd.base.name)
              or (sd.npc_base and sd.npc_base.name) or "?"
        end)
        beacon("AIM 软锁摘除: 快速丢球官方锁定[" .. tostring(okn and nm or "?")
            .. "]不在筛选内 → 走准星方向")
      end
    end
    local r = { orig(self) }
    -- v45: 拟真失误(仅本地玩家的球; 瞄准阶段inThrow=false不掷, 释放后每球一次)
    if ENABLED and self.inThrow then
      local isl = false
      pcall(function() isl = self.owner ~= nil and self.owner.isLocal == true end)
      if isl then
        if REL[self] ~= true then
          REL[self] = true
          miss_roll(self)
        end
        local m = self.__roco_miss
        if m and m.miss and m.dir then
          self.Direction = m.dir
          self.AngleOffset = m.ao
        end
      end
    else
      REL[self] = false
    end
    return table.unpack(r)
  end
  beacon("AimAssist: ThrowBuff已挂钩(软锁筛选化+拟真失误)", true)
  return true
end

local function try_hook_throwbuff(api)
  local ok, cls = pcall(function()
    return package.loaded["NewRoco.Modules.Core.Scene.Component.Buff.ScenePlayerThrowBuff"]
  end)
  if ok and type(cls) == "table" then
    hook_throwbuff(api, cls)
  end
end

-- v47.1: 出包监视(实证"自动=手动同消息"): 投掷链5条协议全记aim_auto.log,
-- 窗口内=自动/窗口外=手动, 用户两颗球一对照即逐包验证同源. 512=BEGIN_THROW
-- (SetInAir后) 514=END_THROW 516=选球同步 518=PROCESS_THROW 6530=CATCH_FINISH.
local ZS_CMDS = { [512] = true, [514] = true, [516] = true, [518] = true, [6530] = true }
local function hook_zonesender(api)
  local zs = _G.ZoneServer
  if type(zs) ~= "table" or type(zs.Send) ~= "function" then
    return false
  end
  if zs.__roco_aim_zs then return true end
  zs.__roco_aim_zs = true
  local function wrap(orig)
    return function(self, cmd, msg, ...)
      local c = tonumber(cmd)
      if c and ZS_CMDS[c] then
        aim_log(string.format("发包%d[%s]", c, NOW <= MOD_UNTIL and "自动" or "手动"))
      end
      return orig(self, cmd, msg, ...)
    end
  end
  zs.Send = wrap(zs.Send)
  if type(zs.SendWithHandler) == "function" then
    zs.SendWithHandler = wrap(zs.SendWithHandler)
  end
  aim_log("ZoneServer出包监视已挂")
  return true
end

function M.init(api)
  -- v47(用户指令): 自瞄日志全关 — init传入的api表为每次新建, 只影响本模块;
  -- 必须在注册class_hooks之前生效(hook闭包触发时别名api.beacon)
  api.beacon = function() end
  local show_tip = api.show_tip
  -- ===== v48: 自动清理污染精灵 = ChessSweep v4.2.3战斗段整套移植(4版本实战验证)
  -- (lazy require战斗类=黑屏铁律; UI访问逐项pcall; 信标前缀"AIM 清理") =====
  local CS_DBG = {}
  local function cs_dbg_once(key, msg)
    if not CS_DBG[key] then
      CS_DBG[key] = true
      aim_log("AIM 清理路径: " .. msg)
    end
  end
  local function battle_main()
    local ok, r = pcall(function()
      local BU = require("NewRoco.Modules.Core.Battle.Common.BattleUtils")
      return BU.GetMainWindow()
    end)
    return ok and r or nil
  end
  local function sub_panel(bm, op)
    local okp, p = pcall(function() return bm:GetSubPanel(op) end)
    return okp and p or nil
  end
  local function change_op(type_num)
    pcall(function()
      local BE = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
      _G.BattleEventCenter:Dispatch(BE.CHANGE_OPERATE_TYPE, type_num, true)
    end)
  end
  local function my_pet_skills()
    local _, r = pcall(function()
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local team = _G.BattleManager.battlePawnManager:GetTeam(Benum.Team.ENUM_TEAM)
      local pets = team and team.pets or {}
      local fallback = nil
      for _, pet in pairs(pets) do
        local onfield = nil
        pcall(function() onfield = pet.card and pet.card:IsExistAtField() end)
        local got = nil
        pcall(function()
          local sc = pet.skillComponent
          if sc and sc.skills then
            got = {}
            for _, sk in pairs(sc.skills) do
              got[#got + 1] = sk
            end
          end
        end)
        if got and #got > 0 then
          if onfield == true then
            return got
          end
          fallback = fallback or got
        end
      end
      return fallback
    end)
    return r
  end
  local function skill_id_of(s)
    local _, sid = pcall(function()
      return (s.skillData and s.skillData.skill_id) or s.skill_id
    end)
    return sid
  end
  local function restraint_mult(ent)
    local okm, m = pcall(function()
      local BU = require("NewRoco.Modules.Core.Battle.Common.BattleUtils")
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local r = BU:GetSkillRestraint(ent)
      local T = Benum.TypeRestraint
      if r == T.ENUM_RESTRAINT_DOUBLE then
        return 3.5
      elseif r == T.ENUM_RESTRAINT then
        return 2
      elseif r == T.ENUM_WEAK then
        return 0.5
      elseif r == T.ENUM_WEAK_DOUBLE then
        return 0.25
      end
      return 1
    end)
    if okm and type(m) == "number" then
      return m
    end
    return 1
  end
  local function skill_power(sid, ent)
    if ent ~= nil then
      local okh, hd = pcall(function() return ent:GetHighestDamage() end)
      if okh and type(hd) == "number" and hd > 0 then
        return hd
      end
    end
    local dam = 0
    local okc, conf = pcall(function()
      return _G.DataConfigManager:GetSkillConf(sid, true)
    end)
    if okc and type(conf) == "table" then
      pcall(function()
        local dp = conf.dam_para
        if type(dp) == "table" and dp[1] then
          dam = tonumber(dp[1]) or 0
        end
      end)
    end
    if ent ~= nil then
      dam = dam * restraint_mult(ent)
    end
    return dam
  end
  local function skill_score(sid, ent)
    local okc, conf = pcall(function()
      return _G.DataConfigManager:GetSkillConf(sid, true)
    end)
    local gate = 0
    if okc and type(conf) == "table" and conf.Skill_Type == 1 then
      gate = 100000
    end
    return gate + skill_power(sid, ent)
  end
  local CLEAN_SK_IDX = 0
  local CLEAN_STUCK = false
  local function press_skill()
    local bm = battle_main()
    if not bm then
      cs_dbg_once("nobm", "bm=nil")
      return
    end
    local _, showing = pcall(function() return bm.isShowing end)
    local _, changing = pcall(function() return bm._inPanelChanging end)
    if showing ~= true or changing == true then
      cs_dbg_once("hide", "bm未显示或翻页中 showing=" .. tostring(showing)
          .. " changing=" .. tostring(changing))
      return
    end
    pcall(function()
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local _, cur = pcall(function() return bm._curOperateType end)
      if cur ~= Benum.Operation.ENUM_SKILL then
        cs_dbg_once("op", "op=" .. tostring(cur) .. " 切技能页")
        change_op(Benum.Operation.ENUM_SKILL)
        return
      end
      local sp = sub_panel(bm, Benum.Operation.ENUM_SKILL)
      if not sp then
        cs_dbg_once("nosp", "技能面板GetSubPanel=nil")
        return
      end
      local okl, list = pcall(function() return sp:GetItemList() end)
      if not okl then
        cs_dbg_once("listerr", "GetItemList异常: " .. tostring(list))
        list = {}
      end
      list = list or {}
      local n_skill, n_no = 0, 0
      local best_it, best_s, best_score = nil, nil, -1
      for i = 1, #list do
        local it = list[i]
        local _, s = pcall(function()
          if not it then
            return nil
          end
          return it.skill or it.skillEntity
        end)
        if s then
          n_skill = n_skill + 1
          local _, can = pcall(function() return it.canCast end)
          if can ~= false then
            local sc = skill_score(skill_id_of(s), s)
            if sc > best_score then
              best_it, best_s, best_score = it, s, sc
            end
          else
            n_no = n_no + 1
          end
        end
      end
      if best_it then
        local okc = pcall(function() best_it:OnItemClick() end)
        if not okc then
          local BE = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
          okc = pcall(function()
            _G.BattleEventCenter:Dispatch(BE.BATTLE_CLICKED_SKILL, best_s)
          end)
        end
        aim_log("AIM 清理 技能: skill_id=" .. tostring(skill_id_of(best_s))
            .. " score=" .. tostring(best_score)
            .. " canCast池=" .. tostring(n_skill - n_no) .. "/" .. n_skill
            .. " click=" .. tostring(okc))
        return
      end
      -- 宠物实体直发兜底(UI不通/字段没读到都走; OnClickedSkill自带合法性校验)
      local skills = my_pet_skills()
      if skills and #skills > 0 then
        local usable = {}
        for _, sk in ipairs(skills) do
          local istmp = nil
          pcall(function()
            istmp = sk.config and sk.config.describe_type
                and _G.Enum.SkillDescribeType.SDT_TEMPORARY ~= nil
                and sk.config.describe_type[1] == _G.Enum.SkillDescribeType.SDT_TEMPORARY
          end)
          if istmp ~= true then
            usable[#usable + 1] = sk
          end
        end
        if #usable > 0 then
          -- 伤害降序轮换: 顶格被FSM校验拒/CD时顺延下一格, 保证有进展
          table.sort(usable, function(a, b)
            return skill_score(skill_id_of(a), a) > skill_score(skill_id_of(b), b)
          end)
          local BE = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
          local s = usable[(CLEAN_SK_IDX % #usable) + 1]
          CLEAN_SK_IDX = CLEAN_SK_IDX + 1
          local okd = pcall(function()
            _G.BattleEventCenter:Dispatch(BE.BATTLE_CLICKED_SKILL, s)
          end)
          aim_log("AIM 清理 技能(实体直发): skill_id=" .. tostring(skill_id_of(s))
              .. " score=" .. tostring(skill_score(skill_id_of(s), s))
              .. " n=" .. #usable .. " ok=" .. tostring(okd))
          return
        end
      end
      if n_skill > 0 and not CLEAN_STUCK then
        CLEAN_STUCK = true
        aim_log("AIM 清理: 技能全在CD/禁用(共" .. n_skill .. "格, " .. n_no
            .. "不可用), 等待下轮")
      end
    end)
  end
  -- 指令输入门(ChessSweep dice_input_open同款): isShowing+非翻页+有效页+面板可见
  -- =游戏真正开放指令输入(回合SELECT态, 服务器驱动); 面板没开时发指令=上一回合
  -- 指令仍在服务器挂账 → "请勿重复选择"弹窗
  local function clean_input_open()
    local ok, r = pcall(function()
      local bm = battle_main()
      if not bm or bm.isShowing ~= true or bm._inPanelChanging == true then
        return false
      end
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local op = bm._curOperateType
      local fields = {
        [Benum.Operation.ENUM_SKILL] = "SkillPanel",
        [Benum.Operation.ENUM_CATCH] = "BallOperation",
        [Benum.Operation.ENUM_ITEM] = "ItemPanel",
        [Benum.Operation.ENUM_CHANGE] = "ChangeDicePanel",
      }
      local field = fields[op]
      if field == nil then
        return false
      end
      local p = bm[field]
      if p ~= nil then
        local okv, vis = pcall(function() return p:IsVisible() end)
        if okv and vis == false then
          return false
        end
      end
      return true
    end)
    return ok and r == true
  end
  -- 确认弹窗点OK(ChessSweep click_dialog_ok同款; v3.4: BtnOk广播是空炮,
  -- 官方程序化OK=OnClickOkButton(true))
  local dlg_last = 0
  local function clean_dialog_ok()
    pcall(function()
      local tm = _G.NRCModuleManager:GetModule("TipsModule")
      if not tm or not tm:HasPanel("UMG_Dialog") then
        return
      end
      local dlg = tm:GetPanel("UMG_Dialog")
      local showing = false
      if dlg then
        local okv, vis = pcall(function() return dlg:GetVisibility() end)
        local okc, closing = pcall(function() return dlg.isClosing end)
        showing = okv and vis ~= _G.UE4.ESlateVisibility.Collapsed
            and not (okc and closing == true)
      end
      if not showing then
        return
      end
      if os.clock() - dlg_last < 1.4 then
        return
      end
      dlg_last = os.clock()
      local okm, donem = pcall(function() return dlg:OnClickOkButton(true) end)
      if not (okm and donem ~= false) then
        if dlg.BtnOk and dlg.BtnOk:IsVisible() and dlg.BtnOk.NxButton then
          dlg.BtnOk.NxButton.OnClicked:Broadcast()
        end
      end
      aim_log("AIM 清理 弹窗: 已点OK")
    end)
  end
  -- 逃跑(看门狗逃生, ChessSweep do_escape同款: 切0页=逃跑页+弹窗OK, 反复调)
  local function do_escape()
    local bm = battle_main()
    if bm and bm.isShowing and not bm._inPanelChanging then
      local ok, cur = pcall(function()
        local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
        return bm._curOperateType == Benum.Operation.ENUM_ESCAPE
      end)
      if not (ok and cur) then
        change_op(0)
        return
      end
    end
    clean_dialog_ok()
  end
  -- v48.1(用户"清理完污染以后还需要自己自动切换到E的丢球"): 战斗结束主动切回
  -- 丢球模式(官方E同款: UI_SetThrowItem(ITEM)+SendChangeSelectedThrowItemReq),
  -- 默认球=可投列表第一颗; 已是球模式早退. 起手看手逻辑仍作兜底.
  local function switch_to_ball(reason)
    pcall(function()
      local pdm = _G.DataModelMgr and _G.DataModelMgr.PlayerDataModel
      local ti = pdm and pdm.GetThrowItemInfo and pdm:GetThrowItemInfo()
      local sel = ti and ti.cur_selected_throw_item
      local TE = _G.ProtoEnum and _G.ProtoEnum.ThrowType
      if sel and TE and sel.cur_selected_throw_type == TE.THROW_BAGITEM then
        return
      end
      local bm = _G.NRCModuleManager:GetModule("BagModule")
      local blist = bm and bm.data and bm.data.GetPlayerThrowBallList
          and bm.data:GetPlayerThrowBallList()
      local def = blist and blist[1]
      if not (def and def.id and def.gid) then
        aim_log("AIM 清理: 切回球失败(背包无可投球) " .. tostring(reason))
        return
      end
      local MME = _G.MainUIModuleEnum
      pcall(function()
        _G.NRCModuleManager:DoCmd(_G.MainUIModuleCmd.UI_SetThrowItem,
            MME.MainUIChooseType.ITEM, def)
      end)
      local MM = _G.NRCModuleManager:GetModule("MainUIModule")
      if MM and MM.SendChangeSelectedThrowItemReq then
        MM:SendChangeSelectedThrowItemReq(MME.MainUIChooseType.ITEM, def)
      end
      aim_log("AIM 清理: 已切回丢球模式(" .. tostring(reason) .. ") 默认球 gid="
          .. tostring(def.gid))
    end)
  end
  -- 污染精灵扫描: is_nightmare反向用(捕捉扫描用它排除, 清理用它选中)
  local function clean_scan()
    local ok, npcs = pcall(function()
      return _G.NRCModuleManager:DoCmd(_G.NPCModuleCmd.GetAllNPC)
    end)
    if not ok or type(npcs) ~= "table" then
      return nil
    end
    local pos = local_player_pos()
    if not pos then
      return nil
    end
    local best, bestd = nil, RANGE * RANGE
    local frdN = 0
    local failN = 0 -- v48.8: 已标记不可清理的(疑似好友/被拒)
    for _, npc in pairs(npcs) do
      if type(npc) == "table" and not npc.isDestroy and npc.viewObj
          and npc.serverData and npc.serverData.npc_base
          and not busy_has(npc) and not scan_is_fighting(npc) then
        if CLEAN_FAIL[npc] then
          failN = failN + 1
        else
        local oknm, isnm = pcall(is_nightmare, npc)
        if oknm and isnm then
          -- v50.36(用户: 伪装精灵被错误识别成污染精灵, 小夜误杀实证): 纯伪装怪
          -- (噩梦命中仅来自shining_mimic_target配置, 真噩梦变异位/战斗态全清)
          -- 不算污染 → 跳过, 不自动切宠打死
          local okmo, mo = pcall(mimic_probe, npc)
          if not (okmo and mo) then
            -- v48.5: 好友的污染精灵打不了(等好友来清) → 清理扫描直接跳过,
            -- 正常丢球不受影响; 计数落节流日志
            local okF2, isfr2 = nightmare_owner_friend(npc)
            if okF2 and isfr2 then
              frdN = frdN + 1
            else
              local okpet, ispet = pcall(function() return npc:IsPet() end)
              if okpet and ispet == true then
                local okp, p = pcall(function() return npc:GetActorLocation() end)
                if okp and p then
                  local dx, dy = p.X - pos.X, p.Y - pos.Y -- v49.1: 水平距离同上
                  local d = dx * dx + dy * dy
                  if d < bestd then
                    bestd = d
                    best = npc
                  end
                end
              end
            end
          end
        end
        end
      end
    end
    return best, frdN, failN
  end
  local function clean_reset(reason)
    CS = 0
    CLEAN_MODE = false
    CLEAN_NPC = nil
    CLEAN_PET = nil
    CLEAN_AT = 0
    CS_BEAT_AT = 0
    CLEAN_FRD_AT = 0
    CLEAN_DONE_AT = 0
    CLEAN_DIE_AT = 0 -- v50.35: 全灭检测门复位
    AUTO_STATE = 0
    AUTO_TARGET = nil
    AUTO_HIT_SENT = false
    AUTO_LAST_BALL_POS = nil
    AUTO_MISS_PTS = nil
    aim_log("AIM 清理: 回待机(" .. tostring(reason) .. ")")
  end
  -- 清理子状态机(CS): 0待机扫描 1选宠 2起手 3丢宠中(复用AUTO_STATE 1→2→3)
  -- 4等进战斗 5战斗攻击 6逃跑收尾. 丢宠链=官方同款: 切宠(516 THROW_PET)→
  -- HandleStatus(AIM_THROW)→蓄力→释放(CreateThrowPetBall球)→命中代触发
  -- PlayerThrowInteractionComponent:SubmitBattle(组件内部组514直发+5s进战监听)
  local function clean_tick(in_battle)
    if CS == 0 then
      if in_battle or AUTO_STATE ~= 0 or NOW < AUTO_NEXT then
        return
      end
      if NOW < CLEAN_PAUSE_AT then
        return
      end
      if NOW < CLEAN_SCAN_AT then
        return
      end
      CLEAN_SCAN_AT = NOW + 30
      local okS, npc, frdN, failN = pcall(clean_scan)
      if not okS then
        aim_log("AIM 清理: 扫描异常 " .. tostring(npc))
        return
      end
      if not npc then
        -- v48.5: 只有好友的污染精灵=打不了(等好友清); v48.8: 已标记不可清理的
        -- (SubmitBattle被拒=疑似好友)也不再试 → 都跳过继续丢球, 10s节流log
        local skipN = (type(frdN) == "number" and frdN or 0)
            + (type(failN) == "number" and failN or 0)
        if skipN > 0 and NOW >= CLEAN_FRD_AT then
          CLEAN_FRD_AT = NOW + 600
          aim_log("AIM 清理: 射程内" .. skipN
              .. "只污染精灵不可清理(好友/疑似好友, 等好友清) → 继续丢球")
        end
        -- v49.4清理收工闩: 本会话清到过且持续2分钟扫不到污染精灵 → 清理支线收工(闩上不再扫)
        -- 不再关自瞄主线: 丢球继续打到hit_stop/无球为止(v49.2误关主线, 3000球中途停, 11-27用户实证)
        if CLEAN_SESS_KILLS > 0 and not CLEAN_FINISHED then
          if CLEAN_DONE_AT == 0 then
            CLEAN_DONE_AT = NOW + math.floor(120 * FPS_EMA)
          elseif NOW >= CLEAN_DONE_AT then
            CLEAN_DONE_AT = 0
            CLEAN_FINISHED = true
            aim_log("AIM 清理: 持续2分钟无污染精灵(本会话"
                .. CLEAN_SESS_KILLS .. "只) → 清理完成, 自瞄继续丢球")
            show_tip("清理完成(本会话" .. CLEAN_SESS_KILLS
                .. "只) → 自瞄继续")
          end
        end
        return
      end
      CLEAN_DONE_AT = 0
      CLEAN_FINISHED = false -- 清到新污染宠=重新武装(收工闩只挡空扫收工, 不挡真活)
      local okn, nm = pcall(function()
        local sd = npc.serverData
        return (sd.base and sd.base.name)
            or (sd.npc_base and sd.npc_base.name) or "?"
      end)
      local okF3, isfr3, oid3 = nightmare_owner_friend(npc)
      CLEAN_NPC = npc
      CLEAN_MODE = true
      CS = 1
      aim_log("AIM 清理: 发现污染精灵 " .. tostring(okn and nm or "?")
          .. " owner=" .. tostring(oid3 or "无")
          .. (okF3 and isfr3 and "(好友!异常)" or "(自己)")
          .. " → 自动切宠进战斗(默认打死)")
      return
    end
    if CS == 1 then
      -- 选宠进手(v48.2): 手上已是宠→直通; 否则 123456选中的宠若是默认家族
      -- (clean_pet_is_default)直接用 → 不是则扫宠物列表按序精确匹配→次选包含
      -- → 都无→停机; v48.6: 顺序=罗隐→迪莫家族, 战败宠(CLEAN_USED)全路跳过
      local okP, selErr, handPet = pcall(function()
        local MME = _G.MainUIModuleEnum
        local pdm = _G.DataModelMgr and _G.DataModelMgr.PlayerDataModel
        local TE = _G.ProtoEnum and _G.ProtoEnum.ThrowType
        local ti = pdm and pdm.GetThrowItemInfo and pdm:GetThrowItemInfo()
        local sel = ti and ti.cur_selected_throw_item
        if sel and TE and sel.cur_selected_throw_type == TE.THROW_PET
            and type(sel.cur_selected_gid) == "number" then
          local p0 = pdm.GetPetDataByGid
              and pdm:GetPetDataByGid(sel.cur_selected_gid)
          if p0 and p0.gid and not CLEAN_USED[p0.gid] then
            return "hand", p0
          end
        end
        local gid = _G.NRCModuleManager:DoCmd(
            _G.MainUIModuleCmd.GetSelectedPetGid)
        local pet = nil
        -- v48.2: 123456当前选中的宠只有是迪莫家族才直接用; 不是→扫列表找
        if type(gid) == "number" and gid > 0 then
          local p1 = pdm and pdm.GetPetDataByGid and pdm:GetPetDataByGid(gid)
          if p1 and p1.gid and clean_pet_is_default(p1)
              and not CLEAN_USED[p1.gid] then
            pet = p1
          end
        end
        if not (pet and pet.gid) then
          local list = pdm and pdm.GetPetData and pdm:GetPetData()
          if type(list) == "table" then
            for _, want in ipairs(CLEAN_PET_NAMES) do
              for _, p in ipairs(list) do
                if type(p) == "table" and p.gid
                    and pet_name_hit(p, want, false)
                    and not CLEAN_USED[p.gid] then
                  pet = p
                  break
                end
              end
              if pet then break end
            end
            if not pet then
              for _, want in ipairs(CLEAN_PET_NAMES) do
                for _, p in ipairs(list) do
                  if type(p) == "table" and p.gid
                      and pet_name_hit(p, want, true)
                      and not CLEAN_USED[p.gid] then
                    pet = p
                    break
                  end
                end
                if pet then break end
              end
            end
          end
        end
        if not (pet and pet.gid) then
          -- v48.9(11-09实战: 全天"已发切宠"0次/11次无宠停机, 而手上已是宠
          -- gid=19140两次直接起手成功 → 名字匹配路全灭=宠名不在罗隐/迪莫家族表
          -- [改名/异名]): 兜底=123456选中宠不看名字直接用(玩家自选战斗宠);
          -- 连选中宠都没有→停机+dump宠物列表诊断
          if type(gid) == "number" and gid > 0 then
            local p2 = pdm and pdm.GetPetDataByGid and pdm:GetPetDataByGid(gid)
            if p2 and p2.gid and not CLEAN_USED[p2.gid] then
              pet = p2
              aim_log("AIM 清理: 无罗隐/迪莫家族名字匹配 → 兜底用123456选中宠 gid="
                  .. tostring(p2.gid) .. " name=" .. tostring(p2.name))
            end
          end
        end
        if not (pet and pet.gid) then
          pcall(function()
            local list = pdm and pdm.GetPetData and pdm:GetPetData()
            local rows = {}
            if type(list) == "table" then
              for i, p in ipairs(list) do
                if i <= 20 and type(p) == "table" then
                  rows[#rows + 1] = tostring(p.gid) .. ":" .. tostring(p.name)
                end
              end
            end
            aim_log("AIM 清理: 无宠停机诊断 GetSelectedPetGid=" .. tostring(gid)
                .. " GetPetData=" .. tostring(type(list)) .. " 前20="
                .. table.concat(rows, ", "))
          end)
          return "nopet"
        end
        CLEAN_PET = pet
        pcall(function()
          _G.NRCModuleManager:DoCmd(_G.MainUIModuleCmd.UI_SetThrowItem,
              MME.MainUIChooseType.PET, pet)
        end)
        local MM = _G.NRCModuleManager:GetModule("MainUIModule")
        if MM and MM.SendChangeSelectedThrowItemReq then
          MM:SendChangeSelectedThrowItemReq(MME.MainUIChooseType.PET, pet)
        end
        return "ok"
      end)
      if not okP then
        clean_reset("选宠异常 " .. tostring(selErr))
        return
      end
      if selErr == "hand" then
        CLEAN_PET = handPet
        CS = 2
        CLEAN_AT = NOW + math.max(60, math.floor(5 * FPS_EMA))
        aim_log("AIM 清理: 手上已是宠(gid=" .. tostring(CLEAN_PET.gid)
            .. ") → 直接起手")
        return
      end
      if selErr ~= "ok" then
        -- v49.4: 清理无可用宠=暂停清理支线10分钟(背包/战败标记不变, 重试无意义), 丢球主线继续
        -- (v49.2在此整体停机+aim=0 → 3000球中途停, 同"支线连累主线"症)
        CLEAN_PAUSE_AT = NOW + math.floor(600 * FPS_EMA)
        CLEAN_DONE_AT = 0
        auto_unlock_ui("清理暂停")
        show_tip("清理暂停10分钟: 无可用宠(无罗隐/迪莫家族且123456未选中宠) → 自瞄继续丢球")
        aim_log("AIM 清理: 无可用宠(无名字匹配且无123456选中宠兜底或全战败标记) → 清理暂停10分钟, 自瞄继续")
        clean_reset("无宠暂停")
        return
      end
      CS = 2
      CLEAN_AT = NOW + math.max(60, math.floor(5 * FPS_EMA))
      aim_log("AIM 清理: 已发切宠(gid=" .. tostring(CLEAN_PET.gid)
          .. " 名=" .. tostring(CLEAN_PET.name) .. ") 等手变宠")
      return
    end
    if CS == 2 then
      -- 等切宠生效(516回包→手变宠), 到点起手(HandleStatus AIM_THROW同款)
      if NOW > CLEAN_AT then
        clean_reset("切宠5秒未生效")
        return
      end
      local okSel = pcall(function()
        local pdm = _G.DataModelMgr and _G.DataModelMgr.PlayerDataModel
        local ti = pdm and pdm.GetThrowItemInfo and pdm:GetThrowItemInfo()
        local sel = ti and ti.cur_selected_throw_item
        local TE = _G.ProtoEnum and _G.ProtoEnum.ThrowType
        return sel and TE and sel.cur_selected_throw_type == TE.THROW_PET
      end)
      if not okSel then
        return -- 未settle, 下帧再看
      end
      local okA, AHM = pcall(require,
          "NewRoco.Modules.Core.Scene.Component.Ability.AbilityHelperManager")
      local okID, AID = pcall(require,
          "NewRoco.Modules.Core.Scene.Component.Ability.AbilityID")
      local helper = okA and okID and AHM and AID and AHM.GetHelper
          and AHM.GetHelper(AID.AIM_THROW)
      if not helper then
        clean_reset("取不到ThrowAbilityHelper")
        return
      end
      local lp = _G.NRCModeManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
      if not lp then
        return
      end
      local okC, cerr = pcall(helper.CanCastAbility, helper, lp, nil)
      if not okC or cerr ~= 0 then
        return -- 起手门没过(骑乘/冷却等), 等到超时
      end
      if pcall(helper.HandleStatus, helper, lp) then
        AUTO_STATE = 1
        AUTO_PENDING_UNTIL = NOW + math.max(60, math.floor(3 * FPS_EMA))
        CS = 3
        aim_log("AIM 清理: HandleStatus已发(丢宠起手) → 复用丢球链")
      else
        clean_reset("HandleStatus调用异常")
      end
      return
    end
    if CS == 3 then
      -- 丢宠循环由AUTO_STATE机器驱动(state1蓄力→state2释放造宠球→state3命中
      -- 代触发SubmitBattle→CS=4); 这里的唯一职责=整体看门狗
      if NOW > CLEAN_AT then
        CLEAN_AT = NOW + math.floor(15 * FPS_EMA) -- 丢宠本身没有固定时长, 续看门狗
      end
      return
    end
    if CS == 4 then
      if in_battle then
        AUTO_STATE = 0
        AUTO_TARGET = nil
        AUTO_HIT_SENT = false
        AUTO_LAST_BALL_POS = nil
        CS = 5
        CLEAN_AT = NOW + math.floor(180 * FPS_EMA)
        CS_BEAT_AT = 0
        CLEAN_SK_IDX = 0
        CLEAN_DIE_AT = NOW + math.floor(10 * FPS_EMA) -- v50.35: 进战+10s才查全灭(初期team空=假true)
        aim_log("AIM 清理: 已进战斗 → 打最高伤技能(默认打死)")
        return
      end
      if NOW > CLEAN_AT then
        -- v48.8(用户报"好友的污染直接停下来了"): 实证好友污染owner_id也为空,
        -- 判别式认作自己的 → 整套切宠/丢宠/SubmitBattle白跑还被服务器拒,
        -- 30帧后又锁同一只=循环卡死丢球. 标记该只不可清理, 本轮不再锁
        -- (←重启清空可重试), 丢球立即恢复.
        if CLEAN_NPC then
          CLEAN_FAIL[CLEAN_NPC] = true
          show_tip("该污染精灵不可清理(疑似好友), 已跳过; 按←重启可重试")
          aim_log("AIM 清理: 10秒未进战斗=服务器拒(疑似好友污染/owner判别失效)"
              .. " → 标记不可清理, 本轮不再试 丢球恢复")
        end
        clean_reset("10秒未进战斗(可能被服务器拒)")
      end
      return
    end
    if CS == 5 then
      if not in_battle then
        -- v48.6: 胜负判定(目标还在场=我方宠战败) → 标记战败宠, 下轮换下一只
        local okW, isWin = pcall(function()
          local n = CLEAN_NPC
          if not n then
            return true
          end
          return n.isDestroy == true or n.viewObj == nil
        end)
        if not okW then
          isWin = true
        end
        if isWin then
          CLEAN_KILLS = CLEAN_KILLS + 1
          CLEAN_SESS_KILLS = CLEAN_SESS_KILLS + 1
          CLEAN_DONE_AT = 0 -- 清到新的=未完成, 完成倒计时重计
          show_tip("污染精灵已清理(累计" .. CLEAN_KILLS .. "), 丢球继续")
          aim_log("AIM 清理: 战斗结束(胜) 累计清理=" .. CLEAN_KILLS)
        else
          local gidL = CLEAN_PET and CLEAN_PET.gid
          local nmL = CLEAN_PET and CLEAN_PET.name
          if gidL then
            CLEAN_USED[gidL] = true
          end
          show_tip("宠战败(" .. tostring(nmL) .. "), 下轮换下一只")
          aim_log("AIM 清理: 战斗结束(负:目标仍在) 宠=" .. tostring(nmL)
              .. " gid=" .. tostring(gidL) .. " → 标记跳过")
        end
        CLEAN_NPC = nil
        CLEAN_MODE = false
        CLEAN_PET = nil
        CS = 0
        CS_BEAT_AT = 0
        AUTO_STATE = 0
        AUTO_NEXT = NOW + math.floor(1.0 * FPS_EMA) -- 留切回球/收尾1秒
        switch_to_ball("战斗结束") -- v48.1: 主动切回丢球(用户指令)
        return
      end
      if NOW > CLEAN_AT then
        CS = 6
        CLEAN_AT = NOW + math.floor(25 * FPS_EMA)
        CS_BEAT_AT = 0
        aim_log("AIM 清理: 战斗看门狗180s → 逃跑")
        return
      end
      if NOW >= CLEAN_DIE_AT then
        -- v50.35(用户报"罗隐死了没有退出战斗"): 我方宠全灭但战斗没结束 → 提前逃跑.
        -- 官方判据 dot-call CheckIsPlayerPetsAllDead(Luac:2191, 空队伍=true);
        -- 进战+10s才起查(初期team空=假true), 之后2s一轮. 命中再手动复核
        -- team.pets 任一 card.hp>0 翻案, 双保险防语义意外.
        CLEAN_DIE_AT = NOW + math.floor(2 * FPS_EMA)
        local okD, allDead = pcall(function()
          local BU = require("NewRoco.Modules.Core.Battle.Common.BattleUtils")
          return BU.CheckIsPlayerPetsAllDead()
        end)
        if not okD then
          allDead = false
        end
        if allDead then
          local anyAlive = false
          pcall(function()
            local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
            local team = _G.BattleManager.battlePawnManager:GetTeam(Benum.Team.ENUM_TEAM)
            for _, pet in pairs(team and team.pets or {}) do
              local hp = nil
              pcall(function() hp = pet.card and pet.card.hp end)
              if type(hp) == "number" and hp > 0 then
                anyAlive = true
                break
              end
            end
          end)
          if not anyAlive then
            local gidD = CLEAN_PET and CLEAN_PET.gid
            local nmD = CLEAN_PET and CLEAN_PET.name
            if gidD then
              CLEAN_USED[gidD] = true
            end
            show_tip("宠阵亡(" .. tostring(nmD) .. ") → 逃跑退出战斗")
            aim_log("AIM 清理: 我方全灭 → 标记宠gid=" .. tostring(gidD) .. " 转逃跑退出战斗")
            CS = 6
            CLEAN_AT = NOW + math.floor(25 * FPS_EMA)
            CS_BEAT_AT = 0
            return
          end
        end
      end
      if NOW >= CS_BEAT_AT then
        CS_BEAT_AT = NOW + 15
        if clean_input_open() then
          press_skill()
        end
      end
      return
    end
    if CS == 6 then
      if not in_battle then
        aim_log("AIM 清理: 逃跑完成 → 回待机(目标未清理)")
        CLEAN_NPC = nil
        CLEAN_MODE = false
        CLEAN_PET = nil
        CS = 0
        CS_BEAT_AT = 0
        AUTO_STATE = 0
        AUTO_NEXT = NOW + math.floor(1.0 * FPS_EMA)
        switch_to_ball("逃跑完成")
        return
      end
      if NOW > CLEAN_AT then
        aim_log("AIM 清理: 逃跑25s未生效 → 强复位(防卡死)")
        CLEAN_NPC = nil
        CLEAN_MODE = false
        CLEAN_PET = nil
        CS = 0
        CS_BEAT_AT = 0
        AUTO_STATE = 0
        switch_to_ball("逃跑强复位")
        return
      end
      if NOW >= CS_BEAT_AT then
        CS_BEAT_AT = NOW + 15
        do_escape()
      end
      return
    end
  end
  -- 主通道: require管线同步包裹 — EndThrowAbility们拿到SceneUtils表之前包装已就位
  api.ext.class_hooks["SceneUtils"] = function(SU)
    return wrap_su(api, SU)
  end
  -- 出手探针经同一管线自动挂钩(EndThrowAbility类表被游戏require的瞬间)
  api.ext.class_hooks["EndThrowAbility"] = function(cls)
    return hook_throwcls(api, cls)
  end
  -- v43: 官方软锁筛选化(ThrowBuff类表被游戏require的瞬间包UpdateDirection)
  api.ext.class_hooks["ScenePlayerThrowBuff"] = function(cls)
    return hook_throwbuff(api, cls)
  end
  -- 兜底: 万一SceneUtils在本模块注册钩子前已被require走, 直查直包当前表
  local ok, SU = pcall(function()
    return require("NewRoco.Modules.Core.Scene.Common.SceneUtils")
  end)
  if ok then
    wrap_su(api, SU)
  end
  hook_catchcls(api)
  try_hook_throw(api)
  try_hook_throwbuff(api)
  pcall(hook_zonesender, api)
  pcall(load_filter, api)
  -- 常驻保活: 帧计数 + 每120帧幂等重查(类表晚加载/热重载换新自动补挂) + 筛选文件热重载
  local n = 0
  local tick = function()
    NOW = NOW + 1
    -- ===== v50.26 官方ThrowBuff探测 =====
    -- 目的: 证实"官方 HandleStatus 起手后, ScenePlayerThrowBuff 到底会不会被创建"
    -- (v47.14 曾判 buffComp:GetBuff("ThrowBuff") 双路由都 nil → mod 因此改走自造球邪路;
    --  但今天官方 OnThrow 球又实测在飞=矛盾, 需重新坐实). 起手15帧后探测一次, 只打日志.
    if PROBE_AT > 0 and NOW >= PROBE_AT then
      PROBE_AT = 0
      pcall(function()
        local lp = _G.NRCModuleManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
        local bc = lp and lp.buffComponent
        local okB, tb = pcall(function() return bc:GetBuff("ThrowBuff") end)
        local aim = false
        pcall(function()
          aim = lp.statusComponent:HasStatus(
              _G.ProtoEnum.WorldPlayerStatusType.WPST_AIMTHROWING)
        end)
        if not (okB and tb) then
          aim_log("探测: 起手15帧后 ThrowBuff=无(GetBuff " .. tostring(okB)
              .. ") 瞄准态=" .. tostring(aim))
        else
          local si = tb.SkillInfo
          local ball = si and si.BallLua
          local sess = ball and ball.ThrowSession
          aim_log("探测: ThrowBuff已创建! inThrow=" .. tostring(tb.inThrow)
              .. " BallLua=" .. tostring(ball ~= nil)
              .. " Session.SeqID=" .. tostring(sess and sess.SeqID)
              .. " 瞄准态=" .. tostring(aim))
        end
      end)
    end
    -- ===== v50.1 球飞行探针(方案5) =====
    -- 目的: 亲眼看清球从出手到落点的每一帧 —— 高度、速度、有没被水面弹开.
    -- 只在有 FLY_PROBE 时工作(一次发射一份), 最多记 90 帧(1.5s), 不拖性能.
    if FLY_PROBE and not FLY_PROBE.ended and FLY_PROBE.vo then
      local fp = FLY_PROBE
      local vo = fp.vo
      fp.frames = fp.frames + 1
      local okP, bp = pcall(function()
        return vo:Abs_K2_GetActorLocation()
      end)
      -- v50.2 修正: 速度在 ProjectileMovement 组件上, 不在 Actor 上
      --   (官方 EndThrowAbility:257 也是 ProjectileMovement.Velocity = ...).
      --   之前读 Actor.Velocity 恒为 0 → 误判"球没飞".
      local okV, bv = pcall(function()
        local pm = vo
            :GetComponentByClass(_G.UE4.UProjectileMovementComponent)
        return pm and pm.Velocity
      end)
      if okP and bp then
        local vz = okV and bv and bv.Z or 0
        local vh = okV and bv and math.sqrt(bv.X * bv.X + bv.Y * bv.Y) or 0
        local ang = (vh > 0.01) and math.deg(math.atan(vz / vh)) or -90
        -- 每 4 帧记一行(够密又不爆日志); 首帧与最后一定记
        if fp.frames <= 3 or fp.frames % 4 == 0 then
          aim_log(string.format(
              "飞行#%d[%s] f=%d Z=%.0f vz=%.0f vh=%.0f 入射角=%.0f°",
              fp.id, tostring(fp.src or "?"), fp.frames, bp.Z, vz, vh, ang))
        end
        -- 结束条件: 球消失 / 超出帧数 / 连续多帧速度近零(避免第一帧就误判"已停")
        local gone = false
        pcall(function()
          gone = not _G.UE.UObject.IsValid(vo)
        end)
        if vh < 20 and math.abs(vz) < 20 then fp.still = (fp.still or 0) + 1
        else fp.still = 0 end
        if gone or fp.frames >= 90 or (fp.still or 0) >= 6 then
          fp.ended = true
          -- v50.9 诊断: 球为何停住? 打印完整状态定位是谁把它冻结了.
          --   怀疑 ①TogglePhysics(false) ②重新attach回玩家 ③ProjectileMovement被停用.
          local pmActive, pmVel, parentName = "?", "?", "?"
          pcall(function()
            local pm = vo:GetComponentByClass(_G.UE4.UProjectileMovementComponent)
            if pm then
              pmActive = tostring(pm.bIsActive)
              pmVel = pm.Velocity and string.format("%.0f,%.0f,%.0f",
                  pm.Velocity.X, pm.Velocity.Y, pm.Velocity.Z) or "nil"
            end
            local att = nil
            if vo.K2_GetAttachedToActor then
              pcall(function() att = vo:K2_GetAttachedToActor() end)
            end
            parentName = att and tostring(att:GetName()) or "无父级"
          end)
          aim_log(string.format(
              "飞行#%d[%s] 结束: f=%d 末Z=%.0f 目标Z=%.0f 结果=%s | pmActive=%s pmVel=%s parent=%s",
              fp.id, tostring(fp.src or "?"), fp.frames, bp.Z, fp.tgtZ,
              gone and "球已回收" or "球连续静止",
              pmActive, pmVel, parentName))
        end
      else
        fp.ended = true
        aim_log("飞行#" .. tostring(fp.id) .. " 结束: 取不到球位置")
      end
    end
    -- v47: 全自动丢球循环(PageDown总开关, 默认关) + 释放调度(瞬发/auto延迟都走
    -- 这里) — 到点+冷却过+瞄准态仍在+未出手才发; 已取消(LocalThrow移除状态)的
    -- 计划直接丢弃; 条目10秒没发出去也清. 派发=官方手动松手同款事件
    -- (ThrowAbilityHelper.HandleStatus:35), 取不到事件枚举才退回直调EndThrow.
    if AUTO_ENABLED then
      -- v47.13: 每30帧实测一次tick速率(EMA), 重算冷却/瞬发帧数 — tick帧率≠60
      -- v47.17: GetWorldDeltaSeconds=世界步长(疑似恒1/60), 不代表tick速率
      -- (v47.16实锤: 释放间隔3-5s按EMA=60折算, 实际1s就到点=1s一发刷服务器)
      -- → 改os.clock测NOW推进速率(换算的真基准), 世界步长降为兜底
      if NOW >= FPS_NEXT_AT then
        FPS_NEXT_AT = NOW + 30
        pcall(function()
          local nowAdv = nil
          if type(os) == "table" and os.clock then
            local clk = os.clock()
            if FPS_LAST_CLK and clk > FPS_LAST_CLK then
              local span = clk - FPS_LAST_CLK
              if span > 0.02 then
                nowAdv = 30 / span
              end
            end
            FPS_LAST_CLK = clk
          end
          if not nowAdv then
            local lp0 = _G.NRCModeManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
            if lp0 and lp0.viewObj then
              local dtF = _G.UE4.UGameplayStatics.GetWorldDeltaSeconds(lp0.viewObj)
              if type(dtF) == "number" and dtF > 0.0001 then
                nowAdv = 1 / dtF
              end
            end
          end
          if nowAdv then
            FPS_EMA = math.floor(0.5 + FPS_EMA * 0.7 + nowAdv * 0.3)
            if FPS_EMA < 30 then FPS_EMA = 30 end
            if FPS_EMA > 400 then FPS_EMA = 400 end
          end
        end)
        -- 冷却=两球出手最小间隔, 语义并入gap("球出手后到下一个球").
        -- v47.22: 冷却=max(1s,gap), 1s地板防频控(13023→中控1091踢线先例);
        -- 原固定1.5s=用户"自动比手动还慢"的主因.
        -- v47.23(用户指令"丢球间隔也要取消"): 冷却=纯gap换算帧, 1s地板已撤
        -- (用户明确要求取消限制自担频控风险; 13023→1091踢线机制不变)
        AUTO_COOLDOWN = math.max(1,
            math.floor((GAP_MIN or 0) / 1000 * FPS_EMA))
        AUTO_INSTANT_FRAMES = math.max(3, math.floor(0.05 * FPS_EMA))
      end
      for b, at in pairs(AUTO_SCHED) do
        if NOW >= at then
          AUTO_SCHED[b] = nil
          if NOW >= AUTO_LAST + AUTO_COOLDOWN then
            -- v47.10: 释放路径全程落日志(此前零日志: v46.2时代代码, "排了没发"与
            -- "压根没排"无法区分; 01:32实测起手成功后瞄准态挂27秒不松=卡在这里)
            local okR, errR = pcall(function()
              local PE = _G.ProtoEnum
              local sc = b.owner and b.owner.statusComponent
              local has = sc and PE and PE.WorldPlayerStatusType
                  and sc:HasStatus(PE.WorldPlayerStatusType.WPST_AIMTHROWING)
                  or false
              aim_log("释放尝试: inThrow=" .. tostring(b.inThrow)
                  .. " statusComp=" .. tostring(sc ~= nil)
                  .. " 瞄准态=" .. tostring(has))
              if b.inThrow ~= true and has then
                local okE, PME = pcall(require,
                    "NewRoco.Modules.Core.PlayerModule.PlayerModuleEvent")
                if okE and type(PME) == "table" and PME.ON_END_THROW
                    and b.owner.SendEvent then
                  b.owner:SendEvent(PME.ON_END_THROW, true)
                  aim_log("释放: SendEvent(ON_END_THROW)已发")
                else
                  aim_log("释放: 退回直调EndThrow(PME=" .. tostring(okE)
                      .. " SendEvent=" .. tostring(b.owner and b.owner.SendEvent ~= nil)
                      .. ")")
                  b:EndThrow(true)
                end
                AUTO_LAST = NOW
              end
            end)
            if not okR then
              aim_log("释放异常: " .. tostring(errR))
            end
          else
            aim_log("释放跳过: 冷却中(1.5s)")
          end
        elseif NOW > at + 600 then
          AUTO_SCHED[b] = nil
          aim_log("释放作废: 计划超10秒未发(瞄准态已被移除?)")
        end
      end
      -- v47 起手循环: 战斗外+未瞄准+选球有效 → scan筛选目标 → HandleStatus起手
      -- v47.3: 战斗判定改ChessSweep实战同款 `BattleManager:IsInBattle()`(方法) —
      -- v47起误写成属性.isInBattle, 拿到的是函数值恒truthy → in_battle恒true →
      -- 起手循环被永久跳过="自动丢球没生效"真凶(aim_auto.log实证: 仅BattleManager
      -- 未加载的早窗漏进一条门日志, 之后玩家在鲸旁手动丢球循环仍零日志)
      -- v47.6: v47.5实测仍零日志 → 唯一解释=整段包在大pcall里某行抛错被整体吞掉
      -- (gate_log没机会跑); 全部改"错误本身落日志" + in_battle/瞄准态两道静默门
      -- 也落日志(节流), 本版日志必说话.
      local okIB, vIB = pcall(function()
        return _G.BattleManager ~= nil and _G.BattleManager:IsInBattle() == true
      end)
      local in_battle = okIB == true and vIB == true
      -- v48 清理驱动: 战斗内外都要跑(CS=5在战斗内打); 放在in_battle门之前.
      -- CS=2/3复用下面的AUTO_STATE机器, 其余状态在这里自走.
      if CLEAN_POLLUTED then
        if not AUTO_ENABLED then
          if CS > 0 then
            pcall(clean_reset, "总开关已关")
          end
        else
          local okCT, errCT = pcall(clean_tick, in_battle)
          if not okCT then
            aim_log("AIM 清理驱动异常: " .. tostring(errCT))
            pcall(clean_reset, "驱动异常")
          end
        end
      end
      if not in_battle then
        if CS >= 4 then
          -- 清理占用期(CS=4等进战斗/战斗内CS=5/6) — 起手循环让路,
          -- 手上是宠, E切球逻辑会捣乱
        elseif AUTO_STATE >= 1 then
          -- v47.11: 释放主路径改由本循环驱动(不依赖OnBegin包装的owner.isLocal —
          -- 01:43实测该包装成功/跳过日志零条=isl静默分支被走). 1=等瞄准态出现,
          -- 2=瞄准态在挂到点释放(官方松手同款事件, 走已实证的lp实体).
          local okCF, errCF = pcall(function()
            local PE = _G.ProtoEnum
            local lp = _G.NRCModeManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
            local sc = lp and lp.statusComponent
            local aiming = (sc and PE and PE.WorldPlayerStatusType
                and sc:HasStatus(PE.WorldPlayerStatusType.WPST_AIMTHROWING))
                or false
            if AUTO_STATE == 1 then
              if aiming then
                -- v47.21: charge=最小-最大毫秒=出手蓄力时间, 每球采样; 档位按时间
                -- 推导(<0.5s=0档 0.5~1s=1档 ≥1s=2档, 与真实蓄力手感一致, 包里
                -- charge_stage与瞄准时长天然对上). miss=失误率在这里掷骰, 偏移向量
                -- 发射时叠加到落点(ThrowBuff不存在→原释放边沿掷骰永远轮不到).
                local ms = AUTO_MIN
                if AUTO_MAX > AUTO_MIN then
                  ms = AUTO_MIN + math.random() * (AUTO_MAX - AUTO_MIN)
                end
                AUTO_CHARGE_MS = ms
                AUTO_STAGE = (ms >= 1000 and 2) or (ms >= 500 and 1) or 0
                local delay = (ms > 0)
                    and math.max(1, math.floor(ms / 1000 * FPS_EMA))
                    or AUTO_INSTANT_FRAMES
                AUTO_STATE = 2
                AUTO_RELEASE_AT = NOW + delay
                AUTO_FAILS = 0
                -- v50.28: 官方链路下, 把目标填进官方 ThrowBuff 的 AutoAimNPC,
                --   让官方 UpdateDirection 把出手方向指向目标(手动开自瞄同款).
                --   ThrowBuff 此时应已由 AimThrowBall:Start → AddBuff 创建.
                if USE_OFFICIAL_THROW and AUTO_AIM_TARGET and AUTO_AIM_TARGET.viewObj then
                  -- v50.30 手调 CastAbility 兜底: 实测 OnStatusChanged 反查链没把
                  --   AIM_THROW 施放起来(casting=false), 这里直接手调 CastAbility
                  --   试图让 AIM_THROW:Start 造球+AddBuff ThrowBuff.
                  pcall(function()
                    local ac = lp.abilityComponent
                    local okA, AID = pcall(require,
                        "NewRoco.Modules.Core.Scene.Component.Ability.AbilityID")
                    local ab
                    if ac and AID then
                      if ac.GetAbilityInternal then
                        ab = ac:GetAbilityInternal(AID.AIM_THROW)
                      else
                        ab = ac:GetAbility(AID.AIM_THROW)
                      end
                    end
                    if ab then
                      -- v50.32 关键: Start 入参必须给全(throwStat + ThrowInfo),
                      --   BP_ThrowBallBase_C:Start 里 `if nil==ThrowInfo then
                      --   Base.Finish;return` → 漏传就永不 Casting/造球.
                      local stat = ProtoEnum.SceneThrowAbilityType.STAT_NORMAL
                      pcall(function()
                        if lp.statusComponent:HasStatus(
                            ProtoEnum.WorldPlayerStatusType.WPST_RIDEALL) then
                          stat = ProtoEnum.SceneThrowAbilityType.STAT_RIDE_WOLF
                        end
                      end)
                      -- ThrowInfo: ThrowItemType=当前选中球(=道具球), ThrowItemInfo=球
                      --   (官方 ChangeBall 同构); AutoAimNPC=锁定目标.
                      local ti, itemInfo = nil, nil
                      pcall(function()
                        local pdm = _G.DataModelMgr and _G.DataModelMgr.PlayerDataModel
                        local tinfo = pdm and pdm.GetThrowItemInfo and pdm:GetThrowItemInfo()
                        ti = tinfo and tinfo.cur_selected_throw_item
                        local gid = ti and ti.cur_selected_gid
                        if type(gid) == "number" and gid >= 0 then
                          itemInfo = _G.NRCModuleManager:DoCmd(
                              _G.BagModuleCmd.GetBagItemByGid, gid)
                        end
                      end)
                      local ThrowInfo = {
                        ThrowItemType = 0,   -- 0=道具球(CreateThrowBagItem分支)
                        ThrowItemInfo = itemInfo,
                        AutoAimNPC = AUTO_AIM_TARGET,
                      }
                      -- Start 分支拦截原因一次性全打印
                      local animOk, hasBuff = false, false
                      pcall(function()
                        local an = lp:GetAnimComponent()
                        animOk = an and an:GetAnimInstance() ~= nil
                      end)
                      pcall(function()
                        hasBuff = lp.buffComponent:HasBuff("ThrowBuff")
                      end)
                      local okCC, cc = pcall(ac.CastAbility, ac, ab, nil, stat, ThrowInfo)
                      aim_log("手调CastAbility: pcall=" .. tostring(okCC)
                          .. " code=" .. tostring(cc)
                          .. " caster=" .. tostring(ab.caster ~= nil)
                          .. " anim=" .. tostring(animOk)
                          .. " hasBuff=" .. tostring(hasBuff)
                          .. " itemInfo=" .. tostring(itemInfo ~= nil)
                          .. " autoAim=" .. tostring(AUTO_AIM_TARGET ~= nil))
                    end
                  end)
                  -- v50.29 底层探测: 查 AIM_THROW 是否真的被 CastAbility 施放
                  pcall(function()
                    local ac = lp.abilityComponent
                    local cur = ac and ac._currentAbility
                    local curName = cur and (cur.name or cur.helper
                        and cur.helper.config and cur.helper.config.id) or "nil"
                    local okA2, AID2 = pcall(require,
                        "NewRoco.Modules.Core.Scene.Component.Ability.AbilityID")
                    -- 只读已实例化的(不调 GetAbilityInternal, 避免副作用取池实例)
                    local ab = ac and AID2 and ac._abilities
                        and ac._abilities[AID2.AIM_THROW]
                    local casting = false
                    pcall(function()
                      casting = ab and ab:IsCasting()
                    end)
                    aim_log("探测ability: _currentAbility=" .. tostring(curName)
                        .. " AIM_THROW实例=" .. tostring(ab ~= nil)
                        .. " AIM_THROW casting=" .. tostring(casting))
                  end)
                  pcall(function()
                    local bc = lp.buffComponent
                    local okTB, tb = pcall(function() return bc:GetBuff("ThrowBuff") end)
                    if not (okTB and tb) then
                      aim_log("填充AutoAimNPC: ThrowBuff不存在(GetBuff="
                          .. tostring(okTB) .. ") 无法锁定目标")
                      return
                    end
                    local si = tb.SkillInfo
                    if not si then
                      aim_log("填充AutoAimNPC: ThrowBuff无SkillInfo")
                      return
                    end
                    si.ThrowInfo = si.ThrowInfo or {}
                    si.ThrowInfo.AutoAimNPC = AUTO_AIM_TARGET
                    -- 同时更新 LockedTarget + Direction(官方 OnBegin/UpdateDirection 同款)
                    tb.LockedTarget = AUTO_AIM_TARGET
                    pcall(function()
                      local sp = tb:GetStartPos()
                      local npc = AUTO_AIM_TARGET.viewObj:Abs_K2_GetActorLocation()
                      tb.Direction = _G.UE4.UKismetMathLibrary.Normal(
                          _G.UE4.UKismetMathLibrary.Subtract_VectorVector(npc, sp))
                    end)
                    aim_log("填充AutoAimNPC: 已锁定目标 →官方出手将自动追踪")
                  end)
                end
                AUTO_TARGET = nil
                AUTO_HIT_SENT = false
                AUTO_LAST_BALL_POS = nil
                AUTO_MISS_PTS = nil
                -- v48: 清理球不掷骰=必中(丢偏=宠扔空地白扔)
                if MISS_MAX and MISS_MAX > 0 and not CLEAN_MODE then
                  local pct = MISS_MIN + math.random() * (MISS_MAX - MISS_MIN)
                  if math.random() * 100 < pct then
                    local ang = math.random() * 6.2831853
                    local mag = 250 + math.random() * 450
                    AUTO_MISS_PTS = {
                      x = math.cos(ang) * mag,
                      y = math.sin(ang) * mag,
                      z = (math.random() - 0.5) * 120,
                    }
                    aim_log(string.format(
                        "失误球: 掷中%.1f%% → 落点偏移(%.0f,%.0f,%.0f)", pct,
                        AUTO_MISS_PTS.x, AUTO_MISS_PTS.y, AUTO_MISS_PTS.z))
                  end
                end
                aim_log("出手成功: 瞄准态已挂 蓄力=" .. tostring(math.floor(ms))
                    .. "ms 档=" .. tostring(AUTO_STAGE) .. "(" .. delay
                    .. "帧后释放)")
                -- v49.5: 确认起手即预热当前选中球(蓄力期正好覆盖资源加载)
                if not CLEAN_MODE then
                  local wb = aim_selected_ball()
                  if wb and wb.id then
                    warm_ball_class(wb.id)
                  end
                  AUTO_GATE_UNTIL = nil -- 新周期: 就绪门截止帧复位
                end
              elseif NOW > AUTO_PENDING_UNTIL then
                AUTO_STATE = 0
                AUTO_FAILS = AUTO_FAILS + 1
                aim_log("起手失败 " .. AUTO_FAILS .. "/3: 3秒内瞄准态未出现")
                if CS == 3 then
                  pcall(clean_reset, "丢宠起手失败一轮")
                end
                if AUTO_FAILS >= 3 then
                  AUTO_ENABLED = false
                  auto_unlock_ui("停机:3次起手失败")
                  show_tip("自动丢球停: 无法起手(检查球已选中/背包有球), 详见log\\aim_auto.log")
                  aim_log("停机: 连续3次起手失败")
                end
              end
            elseif AUTO_STATE == 3 then
              -- v47.17: 验证改看服务器捕捉应答(OnCatchRsp钩子落LAST_CATCH_RSP).
              -- IsCatching是假成功: StartCatchPetInner无条件缓存Session, 服务器拒了
              -- 它也=true(v47.16实锤: 50079连拒6发验证全"成功"→实际1s一发刷服务器,
              -- GAP形同虚设). code==0=服务器受理(真捕捉流程); ≠0=拒(球回手动画);
              -- 窗口内无应答=再延窗(至多3窗), 仍无=无效.
              -- v47.21: 球穿模不触发捕捉修复 — 官方命中=宠物BP碰撞体overlap事件
              -- (BP_NPCCharacter_C:OnThrowItemEnter, 蓝图资产内绑定, mod造的球
              -- 物理组件不会被官方 overlap 捕获) → 每帧自测球↔目标距离, <160
              -- (≈官方碰撞边缘)就代触发官方命中处理: 球实体EnsureComponent
              -- (CatchPetComponent)+StartCatchPet(目标) — 与BP:591-592命中支
              -- 逐字同款(官方StartCatchPet内先CheckCanCatch再StartCatchPetInner
              -- 组514直发服务器, 全是官方代码原路径).
              if AUTO_TARGET and not AUTO_HIT_SENT and MY_BALL
                  and MY_BALL.viewObj and AUTO_TARGET.viewObj then
                local okHT, dHit = pcall(function()
                  local KM = _G.UE4.UKismetMathLibrary
                  local bp = MY_BALL.viewObj:Abs_K2_GetActorLocation()
                  local tp2 = AUTO_TARGET.viewObj:Abs_K2_GetActorLocation()
                  local d = KM.Vector_Distance(bp, tp2)
                  -- v49.8: 瞬到球速(2帧级)逐帧点位必穿隧 → 与上一帧位置连成
                  -- 线段测距, 点距/线段距取小者(静止球两者恒同值)
                  if AUTO_LAST_BALL_POS then
                    local ds = seg_hit_dist(AUTO_LAST_BALL_POS[1],
                        AUTO_LAST_BALL_POS[2], AUTO_LAST_BALL_POS[3],
                        bp.X, bp.Y, bp.Z, tp2.X, tp2.Y, tp2.Z)
                    if ds < d then d = ds end
                  end
                  AUTO_LAST_BALL_POS = { bp.X, bp.Y, bp.Z }
                  return d
                end)
                if okHT and type(dHit) == "number" and dHit < 160 then
                  AUTO_HIT_SENT = true
                  if CLEAN_MODE then
                    -- v48 清理: 丢宠命中=进战斗(官方PlayerThrowInteractionComponent
                    -- :SubmitBattle同款: owner=玩家实体EnsureComponent, 组件内部组
                    -- 514(THROW_PET+TRIG_PET_INTERACT+targetInfo)直发服务器+5s进战
                    -- 监听; ret=0官方自动回收球). 不计hit_stop(只数捕捉球).
                    local okSB, errSB = pcall(function()
                      local PTIC = require(
                          "NewRoco.Modules.Core.Scene.Component.Interaction"
                          .. ".PlayerThrowInteractionComponent")
                      local comp = lp.EnsureComponent and lp:EnsureComponent(PTIC)
                      if not (comp and comp.SubmitBattle) then
                        error("EnsureComponent(PTIC)失败")
                      end
                      comp:SubmitBattle(MY_BALL.ThrowSession, AUTO_TARGET, nil)
                    end)
                    AUTO_STATE = 0
                    AUTO_TARGET = nil
                    if okSB then
                      CS = 4
                      CLEAN_AT = NOW + math.floor(10 * FPS_EMA)
                      aim_log("AIM 清理: 宠已命中(dist=" .. math.floor(dHit)
                          .. ") → SubmitBattle已发 等进战斗")
                    else
                      aim_log("AIM 清理: SubmitBattle异常 " .. tostring(errSB))
                      pcall(clean_reset, "SubmitBattle异常")
                    end
                  else
                    -- v48: 命中计数(hit_stop)
                    AUTO_HITS = AUTO_HITS + 1
                    local okCP, errCP = pcall(function()
                      local CPC = require(
                          "NewRoco.Modules.Core.Scene.Component.Interaction.CatchPetComponent")
                      local comp = MY_BALL.EnsureComponent
                          and MY_BALL:EnsureComponent(CPC)
                      if comp and comp.StartCatchPet then
                        comp:StartCatchPet(AUTO_TARGET)
                        aim_log("命中: 球到目标近距(" .. math.floor(dHit)
                            .. ") → StartCatchPet代触发(官方BP命中支同款)")
                      else
                        aim_log("命中异常: 球无CatchPetComponent能力(Ensure="
                            .. tostring(MY_BALL.EnsureComponent ~= nil) .. ")")
                      end
                    end)
                    if not okCP then
                      aim_log("命中代触发异常: " .. tostring(errCP))
                    end
                    if HIT_STOP > 0 and AUTO_HITS >= HIT_STOP then
                      AUTO_ENABLED = false
                      auto_unlock_ui("停机:命中上限")
                      show_tip("自动丢球停: 已命中" .. AUTO_HITS .. "球(上限"
                          .. HIT_STOP .. ") → 自瞄自动关")
                      aim_log("停机: 命中上限 hit_stop=" .. HIT_STOP
                          .. " 已命中" .. AUTO_HITS .. " → 自动关")
                      wsw_aim_off() -- v49.2: 达量=自然完成, 写aim=0防轮询重启循环
                    end
                  end
                end
              end
              if NOW >= AUTO_VERIFY_AT then
                if CLEAN_MODE then
                  -- v48: 清理球无捕捉应答(LAST_CATCH_RSP恒空) — 2s窗(8×0.25s)内
                  -- 没代触发SubmitBattle=宠球落地/未达标 → 回待机重扫. 宠还在手上,
                  -- 下轮正常丢球由起手看手逻辑自动E切回球.
                  AUTO_STATE = 0
                  AUTO_TARGET = nil
                  if CS == 3 then
                    pcall(clean_reset, "宠球未命中(2s无进战)")
                  end
                  return
                end
                local rsp = LAST_CATCH_RSP
                if rsp and rsp.code == 0 then
                  AUTO_STATE = 0
                  AUTO_FAILS = 0
                  AUTO_TARGET = nil
                  REJ79_N = 0 -- v49.5: 受理=50079连拒计数清零
                  aim_log("释放确认: 服务器受理捕捉(ret_code=0)")
                elseif rsp and rsp.code ~= 0 then
                  -- v49.5(方案B): 50079=找不到开始投掷信息(典型=球没真碰上目标:
                  -- 球类不对/位置不合法如水下宠) — 同目标单独计数, 连3次→拉黑60s
                  -- 停打, 不再1s一发刷服务器(13023频控踢线红线). 其它code照旧
                  -- 8连停机.
                  if rsp.code == 50079 and AUTO_TARGET then
                    local ok79, uid79 = pcall(function()
                      return AUTO_TARGET:GetServerId()
                    end)
                    uid79 = ok79 and uid79 or nil
                    if REJ79_UID ~= uid79 then
                      REJ79_UID = uid79
                      REJ79_N = 0
                    end
                    REJ79_N = REJ79_N + 1
                    if REJ79_N >= 3 and uid79 then
                      BLACK79[uid79] = NOW + math.floor(5 * FPS_EMA)
                      REJ79_N = 0
                      REJ79_UID = nil
                      AUTO_STATE = 0
                      AUTO_TARGET = nil
                      AUTO_FAILS = 0
                      aim_log("释放: 50079连拒3次 → 目标拉黑5s"
                          .. "(球碰不上/位置不合法, 防持续刷包)")
                      show_tip("自动丢球: 该目标连续被服务器拒, 拉黑5秒")
                    else
                      AUTO_STATE = 2
                      AUTO_FAILS = AUTO_FAILS + 1
                      aim_log("释放被拒 " .. AUTO_FAILS .. "/8: ret_code=50079 ("
                          .. REJ79_N .. "/3)")
                    end
                  else
                    AUTO_STATE = 2
                    AUTO_FAILS = AUTO_FAILS + 1
                    aim_log("释放被拒 " .. AUTO_FAILS .. "/8: ret_code="
                        .. tostring(rsp.code))
                    if AUTO_FAILS >= 8 then
                      AUTO_ENABLED = false
                      auto_unlock_ui("停机:8次释放被拒")
                      show_tip("自动丢球停: 连续8次被服务器拒, 详见log\\aim_auto.log")
                      aim_log("停机: 连续8次释放被拒(防持续刷包)")
                    end
                  end
                else
                  -- v47.18: 真实弹道=球要飞0.4~1.2s+应答往返, 窗口内无应答且没进
                  -- 捕捉=未命中(球落地/回手, 官方已自走失败回收)=正常miss不计失败;
                  -- 被服务器拒(code≠0)才计8连停机. v47.22: 窗0.5s→0.25s×8(2s判miss,
                  -- 0.5s窗时应答到了也要干等半秒才被看见=无谓拖慢循环)
                  AUTO_VERIFY_AT = NOW + math.max(5, math.floor(0.25 * FPS_EMA))
                  AUTO_VERIFY_N = (AUTO_VERIFY_N or 0) + 1
                  if AUTO_VERIFY_N >= 8 then
                    AUTO_STATE = 0
                    AUTO_TARGET = nil
                    N_MISS = N_MISS + 1
                    REJ79_N = 0 -- v49.5: 未命中≠被拒, 连拒计数清零
                    aim_log("释放: 未命中(3秒无捕捉应答, 球已落地/回手) → 下轮")
                  end
                end
              end
            elseif aiming then
              -- v47.14: 释放整段换成官方"球命中"等价物=StartCatchPet.
              -- (v47.12/13实锤: HandleStatus只加状态不启ability, ThrowBuff根本
              -- 不存在, EndThrow/SendEvent全是死路; 官方道具球命中=
              -- BP_NPCCharacter_C:592 CatchComp:StartCatchPet(目标), 组件挂球实体,
              -- 球用官方NPCModuleCmd.CreateThrowBagItem现造(ChangeBall同款),
              -- GID/throw_id全在球.ThrowSession上, 514(END_THROW, THROW_BAGITEM
              -- +CATCH)由StartCatchPetInner自己组包直发服务器.)
              if NOW >= AUTO_RELEASE_AT and NOW >= AUTO_LAST + AUTO_COOLDOWN then
                -- v50.27重构(源码坐实): 官方链路释放 = RemoveStatus(瞄准态) →
                --   AbilityComponent:OnStatusChanged(REMOVE) → CastAbility(END_THROW)
                --   → EndThrowAbility:OnThrow → 球C++ OnThrowStart → 发512 → 飞行
                --   → 命中 → StartCatchPet发514. mod 全程只需松手, 不造球不发射.
                if USE_OFFICIAL_THROW and not CLEAN_MODE then
                  AUTO_STATE = 3
                  AUTO_VERIFY_AT = NOW + math.max(5, math.floor(0.25 * FPS_EMA))
                  AUTO_VERIFY_N = 0
                  AUTO_LAST = NOW
                  AUTO_NEXT = NOW + math.floor(
                      (GAP_MIN + math.random() * (GAP_MAX - GAP_MIN))
                      / 1000 * FPS_EMA)
                  MOD_UNTIL = NOW + 600
                  local okO, errO = pcall(function()
                    local sc = lp.statusComponent
                    local Id = _G.ProtoEnum.WorldPlayerStatusType.WPST_AIMTHROWING
                    sc:RemoveStatus(Id, _G.ProtoEnum.WPST_OpCode.WPST_OPCODE_REMOVE, 1)
                    aim_log("释放: 官方松手(RemoveStatus瞄准态) → 等官方END_THROW发球")
                  end)
                  if not okO then
                    aim_log("释放: 官方松手异常 " .. tostring(errO))
                  end
                  return
                end
                -- v49.5 真球类就绪门(在AUTO_STATE=3之前, 顺延不占3态验证窗):
                -- BallRes没加载完就造球=通用"Ball"基类(普通球样貌+普通物理,
                -- can_dive全废=水下宠捕不到). 未就绪→预热+顺延0.25s重试至多4s,
                -- 超时照丢(兜底通用球)记log. CLEAN_MODE宠球不走此门.
                if not CLEAN_MODE then
                  local gi = aim_selected_ball()
                  local gidB = gi and gi.id
                  if gidB and not ball_class_ready(gidB) then
                    if not AUTO_GATE_UNTIL then
                      AUTO_GATE_UNTIL = NOW + math.floor(4 * FPS_EMA)
                      aim_log("释放: 真球类未就绪(id=" .. gidB
                          .. ") → 预热等待中(至多4s)")
                    end
                    if NOW < AUTO_GATE_UNTIL then
                      warm_ball_class(gidB)
                      AUTO_RELEASE_AT = NOW
                          + math.max(5, math.floor(0.25 * FPS_EMA))
                      return
                    end
                    aim_log("释放: 真球类预热超时(id=" .. gidB
                        .. ") → 照丢(兜底=通用球, 水下宠必拒)")
                  end
                  AUTO_GATE_UNTIL = nil
                end
                AUTO_STATE = 3 -- 先落状态防同帧二次派发
                AUTO_VERIFY_AT = NOW + math.max(5, math.floor(0.25 * FPS_EMA))
                AUTO_VERIFY_N = 0
                AUTO_LAST = NOW
                AUTO_NEXT = NOW + math.floor(
                    (GAP_MIN + math.random() * (GAP_MAX - GAP_MIN))
                    / 1000 * FPS_EMA) -- ms→帧(按实测fps)
                MOD_UNTIL = NOW + 600
                local okR, errR = pcall(function()
                  -- v48: 清理球目标=扫描锁定的污染精灵(不重扫: scan排除nightmare,
                  -- 重扫永远找不到它); 普通球照旧每发重扫最近可捕目标
                  local t = CLEAN_NPC
                  if CLEAN_MODE then
                    if not (t and t.viewObj) then
                      pcall(clean_reset, "释放时目标已消失")
                      return
                    end
                  else
                    local pos = local_player_pos()
                    t = pos and scan(api, pos) or nil
                    -- v49.5: 50079拉黑期目标跳过(过期顺手摘除)
                    if t then
                      local okB, uidB = pcall(function()
                        return t:GetServerId()
                      end)
                      local blk = okB and uidB and BLACK79[uidB]
                      if blk then
                        if NOW < blk then
                          t = nil
                        else
                          BLACK79[uidB] = nil
                        end
                      end
                    end
                    if not t then
                      AUTO_STATE = 0
                      AUTO_TARGET = nil
                      aim_log("释放: 射程内已无目标(含拉黑中) → 本轮回待机")
                      return
                    end
                  end
                  -- v47.16: 选球表(cur_selected_throw_item)只有gid+type没有id
                  -- (ProtoMessage:newThrowItemInfo实证) → 直接喂CreateThrowBagItem
                  -- =引擎按缺省建普通球, 514里gid/item_conf_id全对不上=服务器
                  -- 2079拒. 修正: 按gid查真背包道具(官方命令GetBagItemByGid,
                  -- 形状含id/gid/num, ChangeBall:239 BallID=item.id同款),
                  -- 查不到/数量0→兜底可投球列表第一颗(GetPlayerThrowBallList).
                  -- v48.11: 造球前先删场上残球(CreateThrowPetBall有
                  -- "场上已有球=拒绝新建"guard; miss的宠球零碰撞飞走后
                  -- 不消失, 残球不删→之后每次造宠球都nil→清理死循环,
                  -- 00:07实战卡3分钟直到←清残留. 原删旧球代码在造球后
                  -- =造失败时永远走不到. 官方ChangeBall:251-253同款
                  -- 先删SkillInfo.BallLua再造新球; CreateThrowBagItem
                  -- 无guard所以普通球miss从不卡, 此处统一先删无害)
                  if MY_BALL and MY_BALL.viewObj then
                    pcall(function()
                      _G.NRCModuleManager:DoCmd(_G.NPCModuleCmd.DeleteThrowPetBall,
                          MY_BALL.viewObj)
                    end)
                    MY_BALL = nil
                  end
                  local ball
                  if CLEAN_MODE then
                    -- v48 清理: 造宠球(ScenePlayerThrowBuff:ChangeBall:216-219
                    -- 官方宠分支同款; BallID=100002, 球visual差异纯客户端,
                    -- 服务器认的是516选宠包+514 throw_type=THROW_PET)
                    local okS, sid = pcall(function() return lp:GetServerId() end)
                    ball = _G.NRCModuleManager:DoCmd(
                        _G.NPCModuleCmd.CreateThrowPetBall, CLEAN_PET,
                        okS and sid or nil)
                    if not ball or not ball.viewObj or not ball.ThrowSession then
                      aim_log("AIM 清理: 造宠球失败(CreateThrowPetBall)")
                      pcall(clean_reset, "造宠球失败")
                      return
                    end
                    aim_log("AIM 清理: 宠球已造(gid=" .. tostring(CLEAN_PET.gid)
                        .. ")")
                  else
                    local pdm2 = _G.DataModelMgr and _G.DataModelMgr.PlayerDataModel
                    local ti = pdm2 and pdm2.GetThrowItemInfo
                        and pdm2:GetThrowItemInfo()
                    local sel = ti and ti.cur_selected_throw_item
                    local item, gidSel = nil, sel and sel.cur_selected_gid
                    if sel and sel.cur_selected_throw_type == 1
                        and type(gidSel) == "number" and gidSel >= 0 then
                      item = _G.NRCModuleManager:DoCmd(
                          _G.BagModuleCmd.GetBagItemByGid, gidSel)
                      if item and (item.num or 0) <= 0 then
                        aim_log("释放: 已选球数量0(gid=" .. tostring(gidSel)
                            .. ") → 找兜底")
                        item = nil
                      end
                    end
                    if not item then
                      local bm = _G.NRCModuleManager:GetModule("BagModule")
                      local blist = bm and bm.data and bm.data.GetPlayerThrowBallList
                          and bm.data:GetPlayerThrowBallList()
                      item = blist and blist[1] or nil
                    end
                    if not item or not item.id or not item.gid then
                      AUTO_STATE = 0
                      aim_log("释放: 背包无可用球(item=" .. tostring(item ~= nil)
                          .. " id=" .. tostring(item and item.id) .. ") → 本轮回待机")
                      return
                    end
                    aim_log("释放: 用球 id=" .. tostring(item.id) .. " gid="
                        .. tostring(item.gid) .. " num=" .. tostring(item.num)
                        .. " fps=" .. tostring(FPS_EMA))
                    local okS, sid = pcall(function() return lp:GetServerId() end)
                    ball = _G.NRCModuleManager:DoCmd(
                        _G.NPCModuleCmd.CreateThrowBagItem, item, nil,
                        okS and sid or nil, false)
                    if not ball or not ball.viewObj then
                      aim_log("释放: 造球失败(CreateThrowBagItem=nil)")
                      return
                    end
                  end
                  MY_BALL = ball
                  AUTO_TARGET = t
                  AUTO_HIT_SENT = false
                  AUTO_LAST_BALL_POS = nil
                  if not CLEAN_MODE then
                    local okTU, TU = pcall(require,
                        "NewRoco.Modules.Core.NPC.ThrowUtils")
                    if okTU and TU and TU.CheckCanCatch then
                      local can, rtype = TU.CheckCanCatch(ball.viewObj, t, true)
                      if not can then
                        -- v50.14 补充诊断(12:42日志"原因=CanThrowInter=true"却仍拒):
                        --   CanCatch() 内部还有3个返回false的分支, 需进一步区分:
                        --   ①canTriggerInteraction ②GetThrowInteractType≠野生宠 ③无战斗选项.
                        local why = "未知"
                        pcall(function()
                          local bv = ball and ball.viewObj
                          local tv = t and t.viewObj
                          local sess = bv and bv.ThrowSession
                          if not sess then
                            why = "球无ThrowSession"
                          elseif not tv or not _G.UE.UObject.IsValid(tv) then
                            why = "目标viewObj无效"
                          elseif not bv or not _G.UE.UObject.IsValid(bv) then
                            why = "球viewObj无效"
                          elseif not tv.CanThrowInter then
                            why = "目标无CanThrowInter能力"
                          else
                            local okCT, ct = pcall(function()
                              return tv:CanThrowInter(bv)
                            end)
                            if okCT and ct == false then
                              why = "CanThrowInter=false"
                            else
                              -- CanThrowInter 通过, 深入查 CanCatch 内部3因
                              local ic = t and t.InteractionComponent
                              local canTrig = t and t.canTriggerInteraction
                              local tit = "?"
                              pcall(function()
                                tit = tostring(t and t:GetThrowInteractType())
                              end)
                              local hasBattle = "?"
                              pcall(function()
                                if ic and ic._options then
                                  for _, v in pairs(ic._options) do
                                    if v.config and v.config.action
                                        and v.config.action.action_type == _G.Enum.ActionType.ACT_BATTLE then
                                      hasBattle = "true"
                                      break
                                    end
                                  end
                                  if hasBattle == "?" then hasBattle = "false" end
                                end
                              end)
                              -- v50.15 补充: canTrigger=false 时, 打出 DisableFlag 位值
                              --   定位是哪个禁用标志没清. Temp=16(bit4) 超出已知4个flag
                              --   (FUNCTION_BAN/NPC_IS_BUSY/WAIT_CATCH_PERFORM/WAIT_CATCH_RSP),
                              --   需运行时枚举 NpcInteractDisableFlag 全表反查bit4真名.
                              local df, dtf = "?", "?"
                              pcall(function()
                                df = tostring(ic and ic.DisableFlag or "无ic")
                                dtf = tostring(ic and ic.DisableFlagTemp or "无ic")
                              end)
                              -- v50.16: 首次拒绝时 dump 枚举表(幂等, 只打一次)
                              if not AIM_FLAG_ENUM_DUMPED then
                                AIM_FLAG_ENUM_DUMPED = true
                                pcall(function()
                                  local oknm, NME = pcall(require,
                                      "NewRoco.Modules.Core.NPC.NPCModuleEnum")
                                  local parts = {}
                                  if oknm and type(NME) == "table"
                                      and type(NME.NpcInteractDisableFlag) == "table" then
                                    for k, v in pairs(NME.NpcInteractDisableFlag) do
                                      parts[#parts + 1] = tostring(k) .. "=" .. tostring(v)
                                    end
                                    table.sort(parts)
                                    aim_log("AIM 禁用flag枚举: " .. table.concat(parts, ", "))
                                  else
                                    aim_log("AIM 禁用flag枚举: 取不到 NpcInteractDisableFlag")
                                  end
                                end)
                              end
                              why = "CanCatch内因: canTrigger=" .. tostring(canTrig)
                                  .. " 交互类型=" .. tit
                                  .. " 战斗选项=" .. hasBattle
                                  .. " DisableFlag=" .. df
                                  .. " Temp=" .. dtf
                            end
                          end
                        end)
                        AUTO_STATE = 0
                        AUTO_TARGET = nil
                        aim_log("释放: CheckCanCatch拒绝(type="
                            .. tostring(rtype) .. " 原因=" .. why .. ") → 本轮回待机")
                        return
                      end
                    end
                  end
                  -- v47.22: 官方释放链逐条复刻(EndThrowAbility:OnThrow +
                  -- ScenePlayerThrowBuff:EndThrow 官方源码逐行对照).
                  -- ★包集=官方手动丢的包集(v47.21曾多发AST_BALL_CHANGE — 复查官方
                  --   OnBegin LocalMode支: 瞄准开始[球在手]不发任何球信息刷新,
                  --   BALL_CHANGE只在"瞄准中换球"才发, 我们从不mid-aim换球 → 删,
                  --   球身份服务器早就知道: 选球包ZONE_CHANGE_SELECTED_THROW_ITEM_REQ
                  --   起手时已发[v47.21 E同款]):
                  -- ①SetChargeLevel(蓄力档+1)+SetInAir(=BEGIN_THROW 532, 官方
                  --    BallLua:OnThrowStart内部同款)
                  -- ②发射: 官方OnThrow按SceneUtils.GetAutoHoming()分两支 —
                  --    开=homing弹(Velocity清零+HomingTarget=目标根组件+加速度
                  --    1e6, 官方"自动瞄准"设置同款弹道, 用户手动开这个设置时
                  --    手动丢就是这样飞); 关=弹道初速直飞. miss球恒走弹道+落点
                  --    偏移(等价官方homing找不到NPC球自然落地).
                  -- ③AST_END_THROW刷新(官方EndThrow: is_throw_success+
                  --    throw_velocity=ClientPos2ServerPos(实际初速))
                  -- ④按官方END_THROW helper的remove_status列表摘状态(官方
                  --    EndThrow同款循环, buff的OnFinish官方清理自动跟着跑)
                  local okL, errL = pcall(function()
                    local KM = _G.UE4.UKismetMathLibrary
                    local SU = require(
                        "NewRoco.Modules.Core.Scene.Common.SceneUtils")
                    local hp = lp.viewObj and lp.viewObj:Abs_K2_GetActorLocation()
                    local tp = t.viewObj and t.viewObj:Abs_K2_GetActorLocation()
                    if not (hp and tp) then
                      aim_log("发射失败: 取不到位置(hp=" .. tostring(hp ~= nil)
                          .. " tp=" .. tostring(tp ~= nil) .. ")")
                      return
                    end
                    pcall(function()
                      local NME = require(
                          "NewRoco.Modules.Core.NPC.NPCModuleEvent")
                      _G.NRCEventCenter:DispatchEvent(
                          NME.ADD_THROW_SESSION_ITEM, ball.ThrowSession)
                    end)
                    local scp = lp.statusComponent
                    local Id = PE.WorldPlayerStatusType.WPST_AIMTHROWING
                    -- 弹道初速(命中目标的抛物线): T=路程/球速(0.4~1.2s, 档位联动
                    -- 球速3500+档×700=官方蓄力手感), 水平=(终点-起点)/T, 垂直补
                    -- 0.5*g*T(g=980). miss球落点加偏移. FVector分量大写(.X/.Y/.Z,
                    -- BattlePlayer:1187实证)
                    local tpAim = tp
                    if AUTO_MISS_PTS then
                      tpAim = KM.Add_VectorVector(tp, _G.UE4.FVector(
                          AUTO_MISS_PTS.x, AUTO_MISS_PTS.y, AUTO_MISS_PTS.z))
                    end
                    local dist = KM.Vector_Distance(hp, tpAim)
                    local dir = tpAim - hp
                    dir:Normalize()
                    -- v50.3 修复(用户报"自动丢全掉在人物前面的水面"):
                    --   原写法 start = hp + 朝目标方向*150 + 抬高80.
                    --   但目标在水下 → "朝目标方向"本身就是朝下的,
                    --   start 落到玩家脚下甚至水里 = 球一生成就在水面 → 必砸在跟前.
                    --   官方 ScenePlayerThrowBuff:GetStartPos(:484-492) 的做法是:
                    --   从**摄像机位置**沿**摄像机朝前方向**推出玩家距离 —— 即"眼前/胸口"
                    --   的标准投掷点, 与看不看水下目标无关. 这里照官方复刻.
                    local start
                    do
                      local okS, sp = pcall(function()
                        local ctrl = lp.viewObj:GetController()
                        local PCM = ctrl and ctrl.PlayerCameraManager
                        if not PCM then return nil end
                        local camLoc = PCM:Abs_GetCameraLocation()
                        local camFwd = KM.GetForwardVector(PCM:GetCameraRotation())
                        local d = KM.Vector_Distance(hp, camLoc)
                        return KM.Add_VectorVector(camLoc,
                            KM.Multiply_VectorFloat(camFwd, d))
                      end)
                      if okS and sp then
                        start = sp
                      else
                        -- 兜底(旧算法, 但不再朝目标方向偏, 改为水平朝前)
                        local fwd = lp.viewObj:GetActorForwardVector()
                        start = KM.Add_VectorVector(hp,
                            KM.Multiply_VectorFloat(fwd, 100))
                        start = KM.Add_VectorVector(start,
                            _G.UE4.FVector(0, 0, 80))
                      end
                    end
                    local stage = AUTO_STAGE or 0
                    if stage < 0 then stage = 0 end
                    if stage > 2 then stage = 2 end
                    local T = dist / (3500 + stage * 700)
                    if T < 0.4 then T = 0.4 end
                    if T > 1.2 then T = 1.2 end
                    local vx = (tpAim.X - start.X) / T
                    local vy = (tpAim.Y - start.Y) / T
                    local vz = (tpAim.Z - start.Z) / T + 490 * T
                    local proj = ball.viewObj
                        :GetComponentByClass(_G.UE4.UProjectileMovementComponent)
                    if not proj then
                      aim_log("发射失败: 球无ProjectileMovement组件")
                      return
                    end
                    -- v50.2 关键修复(用户实证: 手动丢正常入水, 只有mod自动丢打水漂):
                    --   官方 EndThrowAbility:236-238 在设速度**之前**做了两件事:
                    --     ballNPC:K2_DetachFromActor(KeepRelative×3)   ← 把球从玩家身上脱开
                    --     ballNPC:Abs_K2_SetActorTransform_WithoutHit(…) ← 用 WithoutHit 版传送
                    --   mod 之前只调了 Abs_K2_SetActorLocation(带碰撞检测), 球仍挂在玩家身上,
                    --   Velocity 设了但位移不按速度走 → 球被"拖"着走 + 水面判定失效 = 打水漂.
                    --   补上官方这两步, 顺序与官方一致(先 detach → 再 WithoutHit 传送).
                    -- v50.6 诊断: 逐个确认这三步到底成没成功 —— 用户报"球飞一半自己回来了",
                    --   且日志显示速度对(3400)但位置几乎不动, 典型的"球没脱离玩家/没真正起飞".
                    --   这些调用全包在 pcall 里, 失败是静默的, 必须显式打出成败.
                    local okD, errD = pcall(function()
                      ball.viewObj:K2_DetachFromActor(
                          _G.UE4.EAttachmentRule.KeepRelative,
                          _G.UE4.EAttachmentRule.KeepRelative,
                          _G.UE4.EAttachmentRule.KeepRelative)
                    end)
                    local okT, errT = pcall(function()
                      ball.viewObj:Abs_K2_SetActorTransform_WithoutHit(
                          _G.UE4.UKismetMathLibrary.Conv_VectorToTransform(start))
                    end)
                    local locNow = nil
                    pcall(function()
                      locNow = ball.viewObj:Abs_K2_GetActorLocation()
                    end)
                    aim_log(string.format(
                        "发射准备: detach=%s%s transform=%s%s 球当前=(%.0f,%.0f,%.0f) 目标起点=(%.0f,%.0f,%.0f)",
                        tostring(okD), okD and "" or ("(" .. tostring(errD) .. ")"),
                        tostring(okT), okT and "" or ("(" .. tostring(errT) .. ")"),
                        locNow and locNow.X or -999, locNow and locNow.Y or -999,
                        locNow and locNow.Z or -999,
                        start.X, start.Y, start.Z))
                    -- 兜底: 万一 WithoutHit 不可用, 退回原来的 SetActorLocation
                    pcall(function()
                      if not ball.viewObj:Abs_K2_GetActorLocation() then
                        ball.viewObj:Abs_K2_SetActorLocation(start)
                      end
                    end)
                    local sess = ball.ThrowSession
                    if sess then
                      sess.Ball = sess.Ball or ball
                      if sess.SetChargeLevel then
                        sess:SetChargeLevel(stage + 1)
                      end
                    end
                    -- 瞄准态先挂满整个蓄力窗, 出手时按官方顺序: 先END_THROW刷新
                    -- +摘状态, 再SetInAir(BEGIN_THROW)+真发射(官方EndThrow在
                    -- ability Start同步跑, 球在OnTick晚1-2帧飞=同序)
                    local cp2 = (scp._statusParams and scp._statusParams[Id])
                        or _G.ProtoMessage:newPlayerStatusCustomParams()
                    cp2.throw_aim_param.aim_type = PE.AimSyncType.AST_END_THROW
                    cp2.throw_aim_param.is_throw_success = true
                    cp2.throw_aim_param.throw_velocity
                        = SU.ClientPos2ServerPos(_G.UE4.FVector(vx, vy, vz))
                    scp:RefreshStatus(Id, 1, PE.WPST_OpCode.WPST_OPCODE_REFRESH,
                        cp2)
                    local okE, ETH = pcall(require,
                        "NewRoco.Modules.Core.Scene.Component.Ability.AbilityHelperManager")
                    local okE2, EID = pcall(require,
                        "NewRoco.Modules.Core.Scene.Component.Ability.AbilityID")
                    local removed = false
                    if okE and okE2 and ETH and EID and ETH.GetHelper then
                      local eh = ETH.GetHelper(EID.END_THROW)
                      if eh and eh.config and eh.config.remove_status then
                        for _, rmv in pairs(eh.config.remove_status) do
                          scp:RemoveStatus(rmv,
                              PE.WPST_OpCode.WPST_OPCODE_REMOVE, 1, true)
                          removed = true
                        end
                      end
                    end
                    if not removed then
                      scp:RemoveStatus(Id, PE.WPST_OpCode.WPST_OPCODE_REMOVE, 1,
                          true)
                    end
                    -- v50.20 修复(源码实锤, 不再靠日志盲猜): 512(BEGIN_THROW)由
                    --   球 BP 的 OnThrowStart() 内部链式触发 —— 官方 EndThrowAbility
                    --   :OnThrow(:260) 在 SetActive(true) 后**必调** BallLua:OnThrowStart(),
                    --   而 OnThrowStart 在球 BP(C++/蓝图)里会 SetInAir→OnBeginThrow→发512
                    --   + 设 InAirPosition. Lua 层 SetInAir/OnBeginThrow 均无调用者=铁证
                    --   512 只能由球BP发. 因此 mod 绝不能手动 SetInAir(会导致与球BP
                    --   双发=50082), 只需保证 OnThrowStart 被调用即可.
                    --   v50.18/v50.19 的手动 SetInAir 全部移除.
                    local launched = "弹道"
                    -- v49.6: 水中目标不走homing — 用户实测真球类后仍贴水面打水漂
                    -- (homing模式触发不了球BP的潜水逻辑), 手动丢能潜水=弹道入水后
                    -- 球BP原生读BALL_ACT.can_dive接管(dive_*参数). 判据=官方
                    -- TweakStandLocation(:152-158)同款 UNRCStatics.
                    -- CheckSurfaceTypeAtLocation==2(水面); 判不出(UE静态缺失)=照旧
                    -- homing不回归. 水中目标走弹道支=与手动丢物理全同, 捕捉触发
                    -- 仍由<160代触发兜底(球真潜到宠旁).
                    local water_target = false
                    if not CLEAN_MODE then
                      local okW, tyW = pcall(function()
                        return _G.UE.UNRCStatics.CheckSurfaceTypeAtLocation(
                            t.viewObj, SU.ConvertAbsoluteToRelative(tp), 100)
                      end)
                      local cws, cwsOk = nil, false
                      pcall(function()
                        cws = t.viewObj.CurWaterState
                        cwsOk = true
                      end)
                      local deep = false
                      pcall(function()
                        local EW = _G.UE and _G.UE.EWaterState
                        deep = EW ~= nil and cws ~= nil
                            and cws >= EW.EWS_DeepWater
                      end)
                      -- v50.33: 双判据取或(官方同款阈值): ①
                      --   CheckSurfaceTypeAtLocation==2(TweakStandLocation:152, 射线
                      --   采样落点表面); ② viewObj.CurWaterState>=EWS_DeepWater
                      --   (RideAllHelper:186, 精灵自身水位状态). 射线判不出(斜视角/
                      --   浅滩)时②兜底, 水下/半潜宠不再漏判.
                      water_target = (okW and tyW == 2) or deep
                      aim_log(string.format(
                          "水面判据: ok=%s ty=%s water=%s | cwsOk=%s cws=%s deep=%s | tp=(%.0f,%.0f,%.0f)",
                          tostring(okW), tostring(tyW), tostring(water_target),
                          tostring(cwsOk), tostring(cws), tostring(deep),
                          tp.X, tp.Y, tp.Z))
                      -- v50.21 诊断(用户"普通球没问题/潜水球有问题"): 打出当前球的
                      --   can_dive + dive 参数, 区分潜水球/普通球在水面目标的差异.
                      pcall(function()
                        local it = aim_selected_ball()
                        local iid = it and it.id
                        local cd, dd = "?", "?"
                        pcall(function()
                          local act = _G.DataConfigManager and _G.DataConfigManager:GetBallAct(iid, true)
                          cd = tostring(act and act.can_dive)
                          dd = tostring(act and act.dive_distance)
                        end)
                        aim_log("球配置: id=" .. tostring(iid)
                            .. " can_dive=" .. cd .. " dive_distance=" .. dd)
                      end)
                    end
                    if CLEAN_MODE then
                      -- v48.4(用户): 清理宠球不受miss影响(v48起CLEAN_MODE跳过
                      -- 掷骰) 且途中不能碰除污染精灵外的任何东西 → 球Actor碰撞
                      -- 全关(穿过地形/路过宠/障碍; 官方BattleUtils:1766同款
                      -- SetActorEnableCollision(false)) + 强制homing(不看官方
                      -- 自动瞄准设置, 目标=污染精灵本体, 官方同款1e6加速度);
                      -- 唯一交互=距离<160代触发SubmitBattle.
                      pcall(function()
                        ball.viewObj:SetActorEnableCollision(false)
                      end)
                      proj.Velocity = _G.UE4.FVector(0, 0, 0)
                      proj.bIsHomingProjectile = true
                      proj.HomingTargetComponent = t.viewObj
                          :K2_GetRootComponent()
                      proj.HomingAccelerationMagnitude = 1000000.0
                      launched = "homing(清理必中,零碰撞)"
                    elseif water_target then
                      -- v50.34(飞行trace实锤, 回退v49.8已实证的瞬到): v50.33解算
                      --   弹道数学正确但引擎不给力 —— 这颗球的ProjectileMovement前
                      --   ~0.8s根本不施加重力(trace: vz恒=初值136, Z直线爬升283→
                      --   488; 有一发f≈45重力才来, 另两发整90帧没来, 球带非零
                      --   pmVel"连续静止"悬在Z=488), 1s级弹道到达点时球还悬在目标
                      --   上方400+cm → 永进不了<160圈. 瞬到Tf=2帧级: 重力未及生效
                      --   球已到宠旁, seg分段检测兜穿隧(v49.8近900发水弹道实证);
                      --   上报throw_velocity仍=解算弹道(上方一行, 服务器所见=手动丢).
                      local Tf = math.max(0.005, 2.0 / FPS_EMA)
                      proj.bIsHomingProjectile = false
                      proj.HomingTargetComponent = nil
                      proj.HomingAccelerationMagnitude = 0
                      proj.Velocity = _G.UE4.FVector(
                          (tpAim.X - start.X) / Tf,
                          (tpAim.Y - start.Y) / Tf,
                          (tpAim.Z - start.Z) / Tf + 490 * Tf)
                      launched = "弹道(水中=瞬到Tf="
                          .. string.format("%.3f", Tf) .. "s)"
                    elseif SU.GetAutoHoming and SU.GetAutoHoming()
                        and not AUTO_MISS_PTS then
                      -- 官方OnThrow homing支(官方自动瞄准设置开=手动丢也这样飞)
                      proj.Velocity = _G.UE4.FVector(0, 0, 0)
                      proj.bIsHomingProjectile = true
                      proj.HomingTargetComponent = t.viewObj
                          :K2_GetRootComponent()
                      proj.HomingAccelerationMagnitude = 1000000.0
                      launched = "homing(官方自动瞄准)"
                    else
                      -- 官方OnThrow弹道支
                      proj.bIsHomingProjectile = false
                      proj.HomingTargetComponent = nil
                      proj.HomingAccelerationMagnitude = 0
                      proj.Velocity = _G.UE4.FVector(vx, vy, vz)
                    end
                    proj:SetActive(true)
                    -- ===== v50.20 修复(源码实锤): 无条件补调 OnThrowStart() =====
                    -- 官方 EndThrowAbility:OnThrow(:260) 在 SetActive(true) 后**必调**
                    --   BallLua:OnThrowStart(); 它定义在球 BP(C++/蓝图), 会链式
                    --   SetInAir→OnBeginThrow→发512(BEGIN_THROW)+设 InAirPosition.
                    --   Lua 层 SetInAir/OnBeginThrow 均无调用者=铁证 512 只能由球BP发.
                    --   所以 mod 不能手动 SetInAir(会双发=50082), 只需确保 OnThrowStart
                    --   无条件被调用即可(与官方逐字一致), 512 由球BP恰好发一次.
                    pcall(function()
                      if ball and ball.OnThrowStart then
                        ball:OnThrowStart()
                        aim_log("OnThrowStart: 已调用")
                      else
                        if ball.viewObj and ball.viewObj.OnThrowStart then
                          ball.viewObj:OnThrowStart()
                          aim_log("OnThrowStart: 从 viewObj 调用")
                        else
                          aim_log("OnThrowStart: 方法不可用(ball="
                              .. tostring(ball ~= nil) .. " vo="
                              .. tostring(ball.viewObj ~= nil) .. ")")
                        end
                      end
                    end)
                    -- v50.2 自检: 设完立刻读回, 确认 Velocity 到底有没有生效.
                    --   上一轮日志显示"设定 vz=-36293, 实测 +10297", 两者完全不同值,
                    --   说明设置被覆盖 / 单位换算 / 引擎重算三者之一.
                    if water_target then
                      pcall(function()
                        local vm = proj.Velocity
                        aim_log(string.format(
                            "速度自检: 设完后 proj.Velocity=(%.0f,%.0f,%.0f) mag=%.0f",
                            vm and vm.X or -1, vm and vm.Y or -1,
                            vm and vm.Z or -1,
                            vm and math.sqrt(vm.X * vm.X + vm.Y * vm.Y
                                + vm.Z * vm.Z) or -1))
                      end)
                    end
                    -- v50.4: 探针已由 OnThrow 钩子统一启动(自动/手动都覆盖), 这里只补
                    --   目标Z/距离这两项 mod 侧才知道的信息; 若钩子尚未触发则兜底新建.
                    if water_target then
                      if FLY_PROBE and not FLY_PROBE.ended then
                        FLY_PROBE.tgtZ = tpAim.Z
                        FLY_PROBE.src = FLY_PROBE.src or "自动"
                        FLY_PROBE.vo = FLY_PROBE.vo or ball.viewObj
                      else
                        FLY_PROBE = { id = (FLY_PROBE and FLY_PROBE.id or 0) + 1,
                                      frames = 0, tgtZ = tpAim.Z, ended = false,
                                      vo = ball.viewObj,
                                      src = "自动(mod起手)" }
                      end
                      aim_log(string.format(
                          "飞行#%d 目标Z=%.0f 起点Z=%.0f 距离=%.0f 来源=%s",
                          FLY_PROBE.id, tpAim.Z, start.Z, dist,
                          tostring(FLY_PROBE.src)))
                    end
                    aim_log(string.format(
                        "发射: dist=%.0f T=%.2fs 档=%d 蓄力=%dms %s v=(%.0f,%.0f,%.0f)",
                        dist, T, stage, math.floor(AUTO_CHARGE_MS or 0),
                        launched, vx, vy, vz))
                  end)
                  if not okL then
                    aim_log("发射异常: " .. tostring(errL))
                  end
                  LAST_CATCH_RSP = nil
                  if not CLEAN_MODE then
                    pcall(function()
                      local ic = t.InteractionComponent
                      local NME = require("NewRoco.Modules.Core.NPC.NPCModuleEnum")
                      if ic and ic.SetInteractionEnable and NME
                          and NME.NpcInteractDisableFlag then
                        ic:SetInteractionEnable(true,
                            NME.NpcInteractDisableFlag.WAIT_CATCH_RSP)
                      end
                      local ai = t.AIComponent
                      if ai and ai.ForceLockForReason and _G.AIDefines
                          and _G.AIDefines.LockReason then
                        ai:ForceLockForReason(false, false,
                            _G.AIDefines.LockReason.INTERACT)
                      end
                    end)
                  end
                end)
                if not okR then
                  aim_log("释放异常: " .. tostring(errR))
                end
              end
            else
              AUTO_STATE = 0
              AUTO_TARGET = nil
              AUTO_HIT_SENT = false
              AUTO_LAST_BALL_POS = nil
              AUTO_MISS_PTS = nil
              if CS == 2 or CS == 3 then
                pcall(clean_reset, "瞄准态中途消失")
              end
              aim_log("释放段退出: 瞄准态已消失(用户取消或已被其他路径释放)")
            end
          end)
          if not okCF then
            gate_log("出手确认异常: " .. tostring(errCF))
          end
        elseif NOW >= AUTO_NEXT and NOW >= AUTO_SCAN_AT then
          AUTO_SCAN_AT = NOW + 30
          if CS > 0 then
            return -- 清理进行中(CS=1选宠/等settle): 不起手不扫描(E切球逻辑会捣乱)
          end
          local okSC, errSC = pcall(function()
            local PE = _G.ProtoEnum
            local lp = _G.NRCModeManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
            local sc = lp and lp.statusComponent
            if not (lp and sc and PE and PE.WorldPlayerStatusType) then
              gate_log("起手待机: 取不到本地玩家(lp=" .. tostring(lp ~= nil)
                  .. " sc=" .. tostring(sc ~= nil) .. " PE=" .. tostring(PE ~= nil) .. ")")
              return
            end
            if sc:HasStatus(PE.WorldPlayerStatusType.WPST_AIMTHROWING) then
              -- v47.11: 接管释放(手动起手同样自动松; 主路径不依赖OnBegin包装)
              AUTO_STATE = 1
              AUTO_PENDING_UNTIL = NOW + math.floor(FPS_EMA)
              gate_log("接管释放: 瞄准态在挂(0→1)")
              return
            end
            local pos = local_player_pos()
            local t, D
            if pos then t, D = scan(api, pos) end
            if t then
              AUTO_AIM_TARGET = t -- v50.28: 起手即存目标, 待填官方 AutoAimNPC
            end
            if not t then
              gate_log(D and ("起手待机: 射程内无目标(n=" .. D.n .. ",筛选掉="
                  .. D.filtered .. ",非宠=" .. D.nopet .. ",结算中=" .. D.busy
                  .. ",无view=" .. D.noview .. ")") or "起手待机: 取不到玩家位置")
              return
            end
            -- v47.21(用户): 起手前必须先看手上是什么球 — cur_selected_throw_item
            -- 就是官方服务器记档的"上次丢的球"(登录即恢复). 拿的不是球(宠/空手)
            -- → 按官方E同款切到丢球模式: UI_SetThrowItem(ITEM,球)=手变球(SceneModule
            -- 进暗灵河同款官方入口) + SendChangeSelectedThrowItemReq=选中包发服务器
            -- (E同款, 回包刷新misc_info); 默认球=可投列表第一颗(ball_list_priority
            -- 排序, 官方E同款默认), 不再瞎等用户手动选球.
            local pdm = _G.DataModelMgr and _G.DataModelMgr.PlayerDataModel
            local ti = pdm and pdm.GetThrowItemInfo and pdm:GetThrowItemInfo()
            local sel = ti and ti.cur_selected_throw_item
            local TE = _G.ProtoEnum and _G.ProtoEnum.ThrowType
            local selOK = sel and TE
                and sel.cur_selected_throw_type == TE.THROW_BAGITEM
                and type(sel.cur_selected_gid) == "number"
                and sel.cur_selected_gid >= 0
            -- v48.3(用户): 手上选中球数量归零→立刻停+提醒, 不静默等不静默换球
            if selOK then
              local hit0 = _G.NRCModuleManager:DoCmd(
                  _G.BagModuleCmd.GetBagItemByGid, sel.cur_selected_gid)
              if not (hit0 and type(hit0.num) == "number" and hit0.num > 0) then
                AUTO_ENABLED = false
                auto_unlock_ui("停机:手上没球了")
                show_tip("手上没球了 去购买或者更换 (按←重启)")
                aim_log("AIM 停机: 手上球没了(gid=" .. tostring(sel.cur_selected_gid)
                    .. " item=" .. tostring(hit0 ~= nil)
                    .. " num=" .. tostring(hit0 and hit0.num) .. ") → 停")
                wsw_aim_off() -- v50.35: 同款补写aim=0(无球=真会话终局)
                return
              end
              AIM_LAST_GID = sel.cur_selected_gid -- v50.35: 记最近球(球尽停机判据)
            end
            if not selOK then
              -- v50.35(用户: "球丢完了自动停止自瞄"): 手上球用尽→游戏会清空选中
              -- (selOK变false走这里=原本默认自动换下一球继续丢). 若刚丢的那颗已空,
              -- =丢完了, 停机而不是静默换球续丢.
              if AIM_LAST_GID then
                local last0 = _G.NRCModuleManager:DoCmd(
                    _G.BagModuleCmd.GetBagItemByGid, AIM_LAST_GID)
                if not (last0 and type(last0.num) == "number" and last0.num > 0) then
                  AUTO_ENABLED = false
                  auto_unlock_ui("停机:当前的球丢完了")
                  show_tip("当前的球丢完了 自瞄停止 (按←重启)")
                  aim_log("AIM 停机: 当前球丢完了(gid=" .. tostring(AIM_LAST_GID)
                      .. ") → 停(不自动换球)")
                  AIM_LAST_GID = nil
                  wsw_aim_off() -- v50.35: 写aim=0, 网页按钮同步灭+防轮询重开
                  return
                end
              end
              local bm = _G.NRCModuleManager:GetModule("BagModule")
              local blist = bm and bm.data and bm.data.GetPlayerThrowBallList
                  and bm.data:GetPlayerThrowBallList()
              local def = blist and blist[1]
              if not (def and def.id and def.gid) then
                AUTO_ENABLED = false
                auto_unlock_ui("停机:手上没球了")
                show_tip("手上没球了 去购买或者更换 (按←重启)")
                aim_log("AIM 停机: 手上非球且背包无可投球(gid="
                    .. tostring(sel and sel.cur_selected_gid) .. ") → 停")
                wsw_aim_off() -- v50.35: 同款补写aim=0(无球=真会话终局)
                return
              end
              local MME = _G.MainUIModuleEnum
              local MM = _G.NRCModuleManager:GetModule("MainUIModule")
              local okSW, errSW = pcall(function()
                _G.NRCModuleManager:DoCmd(_G.MainUIModuleCmd.UI_SetThrowItem,
                    MME.MainUIChooseType.ITEM, def)
                if MM and MM.SendChangeSelectedThrowItemReq then
                  MM:SendChangeSelectedThrowItemReq(MME.MainUIChooseType.ITEM, def)
                end
              end)
              aim_log("手上非球模式 → 已切丢球模式(官方E同款) 默认球 id="
                  .. tostring(def.id) .. " gid=" .. tostring(def.gid)
                  .. " sw=" .. tostring(okSW)
                  .. (okSW and "" or (" err=" .. tostring(errSW))))
            end
            local okA, AHM = pcall(require,
                "NewRoco.Modules.Core.Scene.Component.Ability.AbilityHelperManager")
            local okID, AID = pcall(require,
                "NewRoco.Modules.Core.Scene.Component.Ability.AbilityID")
            local helper = okA and okID and AHM and AID and AHM.GetHelper
                and AHM.GetHelper(AID.AIM_THROW)
            if not helper then
              gate_log("起手待机: 取不到ThrowAbilityHelper(AHM=" .. tostring(okA)
                  .. " AbilityID=" .. tostring(okID and AID ~= nil) .. ")")
              return
            end
            local okC, cerr = pcall(helper.CanCastAbility, helper, lp, nil)
            if not okC or cerr ~= 0 then
              gate_log("起手待机: CanCast拒绝(pcall=" .. tostring(okC)
                  .. " code=" .. tostring(cerr) .. ")")
              return
            end
            if pcall(helper.HandleStatus, helper, lp) then
              AUTO_STATE = 1
              PROBE_AT = NOW + 15 -- v50.26探测: 起手15帧后查一次官方ThrowBuff是否创建
              AUTO_PENDING_UNTIL = NOW + math.max(60, math.floor(3 * FPS_EMA))
              local okn, nm = pcall(function()
                local sd = t.serverData
                return (sd.base and sd.base.name)
                    or (sd.npc_base and sd.npc_base.name) or "?"
              end)
              aim_log("起手已发: HandleStatus(AIM_THROW) 目标="
                  .. tostring(okn and nm or "?"))
            else
              aim_log("HandleStatus调用异常")
            end
          end)
          if not okSC then
            gate_log("起手循环异常: " .. tostring(errSC))
          end
        end
      elseif AUTO_STATE == 0 and NOW >= AUTO_SCAN_AT then
        AUTO_SCAN_AT = NOW + 30
        gate_log("起手待机: 战斗判定挡(IsInBattle=" .. tostring(vIB)
            .. (okIB == false and " pcall失败:" .. tostring(vIB) or "") .. ")")
      end
    end
    n = n + 1
    if n >= 120 then
      n = 0
      local ok2, SU2 = pcall(function()
        return require("NewRoco.Modules.Core.Scene.Common.SceneUtils")
      end)
      if ok2 then
        wrap_su(api, SU2)
      end
      hook_catchcls(api)
      try_hook_throw(api)
      try_hook_throwbuff(api)
      pcall(hook_zonesender, api)
      pcall(load_filter, api)
    end
  end
  api.ext.ticks[#api.ext.ticks + 1] = tick
  -- v47.12: 官方Log.Error镜像进aim_auto.log — EndThrow链路内部的官方报错只进游戏
  -- 自家bqLog(11-05后加密解不开), 挂这里才能看到释放链的真实死因
  pcall(function()
    local LogT = _G.Log
    if type(LogT) == "table" and type(LogT.Error) == "function"
        and not LogT.__aim_err_hook then
      local raw = LogT.Error
      LogT.Error = function(...)
        local parts = {}
        for i = 1, select("#", ...) do
          parts[#parts + 1] = tostring(select(i, ...))
        end
        aim_log("官方Log.Error: " .. table.concat(parts, " "))
        return raw(...)
      end
      LogT.__aim_err_hook = true
      aim_log("init: Log.Error镜像已挂")
    end
  end)
  -- v49.1网页化: 辅助总开关改网页dock按钮(config/WebSwitches.txt aim=1/0, ~1秒生效;
  -- 缺文件/缺键=不干预), 游戏内热键←已移除. 自动丢球是否随总开关由autoon决定
  -- (autoon=1=丢球开关参与, autoon=0=纯自瞄).
  local WSW = (((type(os) == "table" and type(os.getenv) == "function")
      and os.getenv("USERPROFILE")) or "C:/Users/WindH")
      .. "/Desktop/rocomods/config/WebSwitches.txt"
  local function web_flag()
    local ok, v = pcall(function()
      local f = io.open(WSW, "r")
      if not f then
        return nil
      end
      local t = f:read("*a") or ""
      f:close()
      return t:match("aim%s*=%s*([01])")
    end)
    return ok and v or nil
  end
  -- v50.27重构: 官方链路切换开关(config/WebSwitches.txt official=1/0, ~1秒生效)
  --   =1 释放走官方松手(RemoveStatus瞄准态)让官方自动发球; =0 走老的自造球发射链.
  local function official_flag()
    local ok, v = pcall(function()
      local f = io.open(WSW, "r")
      if not f then
        return nil
      end
      local t = f:read("*a") or ""
      f:close()
      return t:match("official%s*=%s*([01])")
    end)
    return ok and v or nil
  end
  local function aim_set(on)
    ENABLED = on
    AUTO_ENABLED = AUTOON_CFG == true and ENABLED or false
    AUTO_STATE = 0
    AUTO_FAILS = 0
    AUTO_NEXT = NOW + 60
    AUTO_TARGET = nil
    AUTO_HIT_SENT = false
    AUTO_LAST_BALL_POS = nil
    AUTO_MISS_PTS = nil
    AUTO_HITS = 0 -- v48: 开关重启=命中计数归零
    CLEAN_USED = {} -- v48.6: 重启=战败宠标记清空(HP外露客户端读不到, 重启=默认全恢复)
    CLEAN_FAIL = {} -- v48.8: 重启=不可清理标记清空(可对疑似好友污染重试)
    AIM_LAST_GID = nil -- v50.35: 球尽停机判据复位
    CLEAN_SESS_KILLS = 0 -- v49.2: 本会话清理数清零(完成自动关判据)
    CLEAN_DONE_AT = 0
    CLEAN_FINISHED = false -- v49.4: 收工闩复位
    CLEAN_PAUSE_AT = 0 -- v49.4: 清理暂停解除
    AUTO_GATE_UNTIL = nil -- v49.5: 就绪门复位
    REJ79_UID, REJ79_N = nil, 0 -- v49.5: 50079连拒计数复位
    BLACK79 = {} -- v49.5: 拉黑表清空(重启=给拉黑目标改过自新机会)
    if CS > 0 then
      pcall(clean_reset, "开关复位")
    end
    GATE_LAST, GATE_AT = "", 0
    auto_unlock_ui(on and "开(清残留)" or "关") -- v47.16: 开关都清, 防上局残留锁
    aim_log("web开关 → 自瞄" .. (ENABLED and "开" or "关")
        .. "/自动丢球" .. (AUTO_ENABLED and "开" or "关")
        .. (AUTOON_CFG == true and "" or "(autoon未开, 不带自动)"))
    show_tip("丢球辅助: "
        .. (ENABLED and ("开(自瞄" .. (AUTOON_CFG == true and "+自动丢球)" or ")"))
            or "关(纯手动)"))
  end
  local web_n = 0
  api.ext.ticks[#api.ext.ticks + 1] = function()
    web_n = web_n + 1
    if web_n % 60 ~= 1 then
      return
    end
    local v = web_flag()
    if v ~= nil and (v == "1") ~= ENABLED then
      aim_set(v == "1")
    end
    -- v50.27: official 开关独立轮询(与 aim 互不影响)
    local ov = official_flag()
    if ov ~= nil and (ov == "1") ~= USE_OFFICIAL_THROW then
      USE_OFFICIAL_THROW = (ov == "1")
      aim_log("web开关 → 官方链路" .. (USE_OFFICIAL_THROW and "开" or "关")
          .. "(释放走官方松手)")
    end
  end
  return true
end

return M
