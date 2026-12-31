import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../widgets/plus/plus_visuals.dart';

class PlusSectionTabs extends StatefulWidget {
  const PlusSectionTabs({
    required this.selectedIndex,
    required this.onSelected,
    super.key,
  });

  static const int sectionCount = 5;
  static const labels = <String>[
    'plus_tab_plus',
    'plus_tab_earn_points',
    'plus_tab_weekly_challenge',
    'plus_tab_achievements',
    'plus_tab_points_history',
  ];

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  State<PlusSectionTabs> createState() => _PlusSectionTabsState();
}

class _PlusSectionTabsState extends State<PlusSectionTabs> {
  final ScrollController _scrollController = ScrollController();

  late final List<GlobalKey> _tabKeys = List<GlobalKey>.generate(
    PlusSectionTabs.sectionCount,
    (_) => GlobalKey(),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _revealSelectedTab();
  }

  @override
  void didUpdateWidget(covariant PlusSectionTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      _revealSelectedTab();
    }
  }

  void _revealSelectedTab() {
    final index = widget.selectedIndex;
    if (index < 0 || index >= _tabKeys.length) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          widget.selectedIndex != index ||
          !_scrollController.hasClients) {
        return;
      }

      final tabContext = _tabKeys[index].currentContext;
      final renderObject = tabContext?.findRenderObject();
      if (renderObject == null || !renderObject.attached) return;

      // Calculate the selected chip's reveal offset against this tab strip's
      // own viewport. This avoids accidentally targeting the PageView's
      // horizontal scroll position when the page changes through a swipe.
      final viewport = RenderAbstractViewport.of(renderObject);
      final requestedOffset =
          viewport.getOffsetToReveal(renderObject, 0.5).offset;
      final position = _scrollController.position;
      final targetOffset = requestedOffset
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();

      if ((position.pixels - targetOffset).abs() < 1) return;
      unawaited(
        _scrollController.animateTo(
          targetOffset,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return SingleChildScrollView(
      controller: _scrollController,
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(
        horizontal: AppSpace.gutter(context),
        vertical: AppSpace.sm,
      ),
      child: Row(
        children: <Widget>[
          for (var i = 0; i < PlusSectionTabs.labels.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: AppSpace.sm),
            Semantics(
              button: true,
              selected: widget.selectedIndex == i,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadii.chip),
                  onTap: () => widget.onSelected(i),
                  child: AnimatedContainer(
                    key: _tabKeys[i],
                    duration: const Duration(milliseconds: 180),
                    constraints: const BoxConstraints(minHeight: 40),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 15,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: widget.selectedIndex == i
                          ? palette.focusFill
                          : palette.idleFillFaint,
                      borderRadius: BorderRadius.circular(AppRadii.chip),
                      border: Border.all(
                        color: widget.selectedIndex == i
                            ? palette.focusFill
                            : palette.hairline,
                      ),
                    ),
                    child: Text(
                      tr(PlusSectionTabs.labels[i]),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.cardTitle.copyWith(
                        color: widget.selectedIndex == i
                            ? palette.onFocus
                            : palette.foreground,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class PlusPointsPreviewCard extends StatelessWidget {
  const PlusPointsPreviewCard({required this.onTap,super.key});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context){
    final p=AppPalette.of(context);
    return Material(color:p.surface,borderRadius:BorderRadius.circular(AppRadii.hero),child:InkWell(onTap:onTap,borderRadius:BorderRadius.circular(AppRadii.hero),
      child:Container(padding:const EdgeInsets.all(AppSpace.lg),decoration:BoxDecoration(borderRadius:BorderRadius.circular(AppRadii.hero),border:Border.all(color:p.hairline)),
        child:Row(children:<Widget>[
          Container(width:44,height:44,decoration:BoxDecoration(color:PlusColors.gold.withValues(alpha:.13),borderRadius:BorderRadius.circular(AppRadii.card)),child:const Icon(Icons.stars_rounded,color:PlusColors.gold,size:24)),
          const SizedBox(width:AppSpace.md),
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:<Widget>[
            Text(tr('plus_points_preview_title'),style:AppType.cardTitle.copyWith(color:p.foreground,fontSize:15)),
            const SizedBox(height:3),
            Text(tr('plus_points_preview_body'),style:AppType.metadata.copyWith(color:p.mutedText)),
          ])),
          const SizedBox(width:AppSpace.sm),Icon(Icons.arrow_forward_ios_rounded,size:16,color:p.mutedText),
        ]),
      ),
    ));
  }
}
class PlusPausedNotice extends StatelessWidget {
  const PlusPausedNotice({super.key});
  @override
  Widget build(BuildContext context){
    final p=AppPalette.of(context);
    return Container(padding:const EdgeInsets.all(AppSpace.lg),decoration:BoxDecoration(color:p.surface,borderRadius:BorderRadius.circular(AppRadii.card),border:Border.all(color:p.hairline)),
      child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:<Widget>[
        Icon(Icons.pause_circle_outline_rounded,color:p.mutedText,size:21),const SizedBox(width:AppSpace.md),
        Expanded(child:Text(tr('plus_topups_paused'),style:AppType.body.copyWith(color:p.mutedText))),
      ]),
    );
  }
}
class PlusEarnPointsPage extends StatelessWidget {
  const PlusEarnPointsPage({super.key});
  @override
  Widget build(BuildContext context)=>_PointsList(storageKey:'plus-earn-points',children:<Widget>[
    const _BalanceHero(),const SizedBox(height:AppSpace.xxl),
    _Heading(title:tr('points_daily_section'),subtitle:tr('points_earn_intro')),
    const SizedBox(height:AppSpace.md),
    _Task(icon:Icons.calendar_today_rounded,title:tr('points_daily_login_title'),body:tr('points_daily_login_body'),cadence:tr('points_daily_cadence')),
    _Task(icon:Icons.play_circle_outline_rounded,title:tr('points_daily_watch_title'),body:tr('points_daily_watch_body'),cadence:tr('points_daily_cadence')),
    _Task(icon:Icons.ondemand_video_rounded,title:tr('points_rewarded_ad_title'),body:tr('points_rewarded_ad_body'),cadence:tr('points_daily_cadence')),
    _Task(icon:Icons.people_alt_outlined,title:tr('points_referral_title'),body:tr('points_referral_body'),cadence:tr('points_one_time_cadence')),
    _Feature(icon:Icons.stars_rounded,title:tr('points_redeem_title'),body:tr('points_redeem_body'),footer:tr('points_locked')),
    const SizedBox(height:AppSpace.lg),const _Secure(),
  ]);
}
class PlusWeeklyChallengePage extends StatelessWidget {
  const PlusWeeklyChallengePage({super.key});
  @override
  Widget build(BuildContext context)=>_PointsList(storageKey:'plus-weekly-challenge',children:<Widget>[
    _Feature(icon:Icons.emoji_events_rounded,title:tr('points_weekly_header'),body:tr('points_weekly_intro'),footer:tr('points_weekly_top_three')),
    const SizedBox(height:AppSpace.xxl),
    _Heading(title:tr('points_leaderboard_title'),subtitle:tr('points_leaderboard_empty')),
    const SizedBox(height:AppSpace.md),
    const _Rank(rank:1,icon:Icons.emoji_events_rounded),
    const _Rank(rank:2,icon:Icons.military_tech_rounded),
    const _Rank(rank:3,icon:Icons.military_tech_rounded),
    const SizedBox(height:AppSpace.xxl),
    _Heading(title:tr('points_weekly_rules_title')),
    const SizedBox(height:AppSpace.md),
    _Rule(number:'01',body:tr('points_weekly_rule_one')),
    _Rule(number:'02',body:tr('points_weekly_rule_two')),
    _Rule(number:'03',body:tr('points_weekly_rule_three')),
    const SizedBox(height:AppSpace.lg),const _Secure(),
  ]);
}
class PlusAchievementsPage extends StatelessWidget {
  const PlusAchievementsPage({super.key});
  @override
  Widget build(BuildContext context)=>_PointsList(storageKey:'plus-achievements',children:<Widget>[
    _Heading(title:tr('plus_tab_achievements'),subtitle:tr('points_achievements_intro')),
    const SizedBox(height:AppSpace.lg),
    _Achievement(title:tr('points_achievement_first_title'),body:tr('points_achievement_first_body')),
    _Achievement(title:tr('points_achievement_streak7_title'),body:tr('points_achievement_streak7_body')),
    _Achievement(title:tr('points_achievement_streak30_title'),body:tr('points_achievement_streak30_body')),
    _Achievement(title:tr('points_achievement_explorer_title'),body:tr('points_achievement_explorer_body')),
    _Achievement(title:tr('points_achievement_regular_title'),body:tr('points_achievement_regular_body')),
    const SizedBox(height:AppSpace.lg),const _Secure(),
  ]);
}
class PlusPointsHistoryPage extends StatelessWidget {
  const PlusPointsHistoryPage({super.key});
  @override
  Widget build(BuildContext context){
    final p=AppPalette.of(context);
    return _PointsList(storageKey:'plus-points-history',children:<Widget>[
      _Heading(title:tr('points_history_title'),subtitle:tr('points_history_server_note')),
      const SizedBox(height:AppSpace.xl),
      Container(width:double.infinity,padding:const EdgeInsets.all(AppSpace.xxxl),decoration:BoxDecoration(color:p.surface,borderRadius:BorderRadius.circular(AppRadii.hero),border:Border.all(color:p.hairline)),
        child:Column(children:<Widget>[
          Icon(Icons.history_rounded,size:36,color:p.mutedText),const SizedBox(height:AppSpace.md),
          Text(tr('points_history_empty_title'),textAlign:TextAlign.center,style:AppType.sectionHeader.copyWith(color:p.foreground)),
          const SizedBox(height:AppSpace.sm),
          Text(tr('points_history_empty_body'),textAlign:TextAlign.center,style:AppType.body.copyWith(color:p.mutedText)),
        ]),
      ),
      const SizedBox(height:AppSpace.lg),const _Secure(),
    ]);
  }
}
class _PointsList extends StatelessWidget {
  const _PointsList({required this.storageKey,required this.children});
  final String storageKey;
  final List<Widget> children;
  @override
  Widget build(BuildContext context){
    final g=AppSpace.gutter(context);
    return Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:760),child:ListView(
      key:PageStorageKey<String>(storageKey),physics:const AlwaysScrollableScrollPhysics(),
      padding:EdgeInsets.fromLTRB(g,AppSpace.lg,g,AppSpace.xxxl+MediaQuery.paddingOf(context).bottom),children:children,
    )));
  }
}
class _BalanceHero extends StatelessWidget {
  const _BalanceHero();
  @override
  Widget build(BuildContext context)=>PlusAurora(borderRadius:BorderRadius.circular(AppRadii.hero),child:Padding(padding:const EdgeInsets.all(AppSpace.xl),child:Row(children:<Widget>[
    const Icon(Icons.stars_rounded,size:34,color:PlusColors.gold),const SizedBox(width:AppSpace.lg),
    Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:<Widget>[
      Text(tr('points_balance_title'),style:AppType.cardTitle.copyWith(color:PlusColors.ink)),
      const SizedBox(height:3),const Text('—',style:TextStyle(fontFamily:'FigtreeBlack',fontSize:30,height:1.1,color:PlusColors.ink)),
      const SizedBox(height:4),Text(tr('points_balance_note'),style:AppType.metadata.copyWith(color:PlusColors.mutedInk)),
    ])),
  ])));
}
class _Heading extends StatelessWidget {
  const _Heading({required this.title,this.subtitle});
  final String title;final String? subtitle;
  @override
  Widget build(BuildContext context){
    final p=AppPalette.of(context);
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:<Widget>[
      Text(title,style:AppType.sectionHeader.copyWith(color:p.foreground)),
      if(subtitle!=null)...<Widget>[const SizedBox(height:4),Text(subtitle!,style:AppType.body.copyWith(color:p.mutedText))],
    ]);
  }
}
class _Task extends StatelessWidget {
  const _Task({required this.icon,required this.title,required this.body,required this.cadence});
  final IconData icon;final String title;final String body;final String cadence;
  @override
  Widget build(BuildContext context){
    final p=AppPalette.of(context);
    return Container(margin:const EdgeInsets.only(bottom:AppSpace.md),padding:const EdgeInsets.all(AppSpace.lg),decoration:BoxDecoration(color:p.surface,borderRadius:BorderRadius.circular(AppRadii.card),border:Border.all(color:p.hairline)),
      child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:<Widget>[
        Container(width:42,height:42,decoration:BoxDecoration(color:p.idleFill,borderRadius:BorderRadius.circular(AppRadii.card)),child:Icon(icon,size:21,color:p.foreground)),
        const SizedBox(width:AppSpace.md),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:<Widget>[
          Text(title,style:AppType.cardTitle.copyWith(color:p.foreground)),const SizedBox(height:4),
          Text(body,style:AppType.body.copyWith(color:p.mutedText)),const SizedBox(height:AppSpace.sm),
          Text(cadence,style:AppType.metadata.copyWith(color:p.mutedText)),
          const SizedBox(height:3),Text(tr('points_locked'),style:AppType.metadata.copyWith(color:p.mutedText)),
        ])),
        const SizedBox(width:AppSpace.sm),Icon(Icons.lock_outline_rounded,size:17,color:p.mutedText),
      ]),
    );
  }
}
class _Feature extends StatelessWidget {
  const _Feature({required this.icon,required this.title,required this.body,required this.footer});
  final IconData icon;final String title;final String body;final String footer;
  @override
  Widget build(BuildContext context)=>PlusAurora(borderRadius:BorderRadius.circular(AppRadii.hero),child:Padding(padding:const EdgeInsets.all(AppSpace.xl),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:<Widget>[
    Icon(icon,size:30,color:PlusColors.gold),const SizedBox(height:AppSpace.lg),
    Text(title,style:AppType.sectionHeader.copyWith(color:PlusColors.ink,fontSize:20)),
    const SizedBox(height:AppSpace.sm),Text(body,style:AppType.body.copyWith(color:PlusColors.mutedInk)),
    const SizedBox(height:AppSpace.md),Text(footer,style:AppType.cardTitle.copyWith(color:PlusColors.gold)),
  ])));
}
class _Rank extends StatelessWidget {
  const _Rank({required this.rank,required this.icon});
  final int rank;final IconData icon;
  @override
  Widget build(BuildContext context){
    final p=AppPalette.of(context);
    final label=switch(rank){1=>tr('points_rank_one'),2=>tr('points_rank_two'),_=>tr('points_rank_three')};
    return Container(margin:const EdgeInsets.only(bottom:AppSpace.sm),padding:const EdgeInsets.all(AppSpace.lg),decoration:BoxDecoration(color:p.surface,borderRadius:BorderRadius.circular(AppRadii.card),border:Border.all(color:p.hairline)),
      child:Row(children:<Widget>[
        Icon(icon,color:rank==1?PlusColors.gold:p.mutedText),const SizedBox(width:AppSpace.md),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:<Widget>[
          Text(label,style:AppType.cardTitle.copyWith(color:p.foreground)),
          Text(tr('points_contender_waiting'),style:AppType.metadata.copyWith(color:p.mutedText)),
        ])),
        Text(tr('points_prize_pending'),textAlign:TextAlign.end,style:AppType.metadata.copyWith(color:p.mutedText)),
      ]),
    );
  }
}
class _Rule extends StatelessWidget {
  const _Rule({required this.number,required this.body});
  final String number;final String body;
  @override
  Widget build(BuildContext context){
    final p=AppPalette.of(context);
    return Padding(padding:const EdgeInsets.only(bottom:AppSpace.md),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:<Widget>[
      Text(number,style:AppType.cardTitle.copyWith(color:PlusColors.gold)),const SizedBox(width:AppSpace.md),
      Expanded(child:Text(body,style:AppType.body.copyWith(color:p.mutedText))),
    ]));
  }
}
class _Achievement extends StatelessWidget {
  const _Achievement({required this.title,required this.body});
  final String title;final String body;
  @override
  Widget build(BuildContext context){
    final p=AppPalette.of(context);
    return Container(margin:const EdgeInsets.only(bottom:AppSpace.md),padding:const EdgeInsets.all(AppSpace.lg),decoration:BoxDecoration(color:p.surface,borderRadius:BorderRadius.circular(AppRadii.card),border:Border.all(color:p.hairline)),
      child:Row(children:<Widget>[
        Container(width:44,height:44,decoration:BoxDecoration(color:p.idleFill,shape:BoxShape.circle),child:const Icon(Icons.emoji_events_outlined,size:21)),
        const SizedBox(width:AppSpace.md),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:<Widget>[
          Text(title,style:AppType.cardTitle.copyWith(color:p.foreground)),const SizedBox(height:3),
          Text(body,style:AppType.body.copyWith(color:p.mutedText)),
        ])),
        const SizedBox(width:AppSpace.sm),Icon(Icons.lock_outline_rounded,size:17,color:p.mutedText),
      ]),
    );
  }
}
class _Secure extends StatelessWidget {
  const _Secure();
  @override
  Widget build(BuildContext context){
    final p=AppPalette.of(context);
    return Container(padding:const EdgeInsets.all(AppSpace.lg),decoration:BoxDecoration(color:p.idleFillFaint,borderRadius:BorderRadius.circular(AppRadii.card)),
      child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:<Widget>[
        Icon(Icons.info_outline_rounded,size:19,color:p.mutedText),const SizedBox(width:AppSpace.md),
        Expanded(child:Text(tr('points_secure_note_body'),style:AppType.metadata.copyWith(color:p.mutedText,height:1.45))),
      ]),
    );
  }
}
