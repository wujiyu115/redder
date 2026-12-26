import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FrameTiming, FramePhase;
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show debugPrintSynchronously,compute;
import 'package:flutter/gestures.dart' show PointerDownEvent, PointerUpEvent;
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart' hide ScrollPosition;
import 'package:reeder/core/router/app_router.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/article_list/widgets/article_list_item.dart';
import 'package:reeder/features/article_list/widgets/article_list_item_compact.dart';
import 'package:reeder/features/article_detail/widgets/auto_scroll_bar.dart';
import 'package:reeder/features/article_detail/widgets/reading_progress.dart';
import 'package:reeder/features/article_detail/widgets/article_header.dart';
import 'package:reeder/features/article_detail/reading_layout.dart';
import 'lab_changes.dart';
import 'package:reeder/features/history/usage_meter.dart';
import 'package:reeder/features/history/usage_page.dart';

final key=GlobalKey(); final bind=WidgetsBinding.instance;
T? findState<T extends State>() {
 T? result;
 void walk(Element e) {
  if(result!=null)return;
  if(e is StatefulElement && e.state is T){result=e.state as T;return;}
  e.visitChildren(walk);
 }
 walk(key.currentContext! as Element);
 return result;
}
final frames=<FrameTiming>[]; final client=HttpClient();
final marks=<(String,int,int)>[];
void log(String msg)=>debugPrintSynchronously('RDLAB $msg');
int now()=>Timeline.now;
Future<void> delay(int ms)=>Future.delayed(Duration(milliseconds:ms));
Future<String> get(String name)async{final r=await (await client.getUrl(Uri.parse('http://127.0.0.1:18621/$name'))).close();return r.transform(utf8.decoder).join();}
T? find<T extends Widget>({bool Function(T w)? where}){T? result; void walk(Element e){if(result!=null)return;final w=e.widget;if(w is T&&(where==null||where(w))){result=w;return;}e.visitChildren(walk);}walk(key.currentContext! as Element);return result;}
VoidCallback? open(int id)=>find<ArticleListItem>(where:(w)=>w.item.id==id)?.onTap??find<ArticleListItemCompact>(where:(w)=>w.item.id==id)?.onTap;
Future<void> until(bool Function() test)async{final start=now();while(!test()){if(now()-start>9000000)throw StateError('missing target');await delay(45);}}
ReadingProgress? progress;
(String,int,int) probe(){final r=progress?.bodyKey.currentContext?.findRenderObject();if(r==null||!r.attached)return ('',0,0);String first='';int imgs=0,painted=0;
void walk(RenderObject o){if(o is RenderParagraph &&o.hasSize&&o.size.height>1){final rect=MatrixUtils.transformRect(o.getTransformTo(null),Offset.zero&o.size);if(rect.bottom>=50&&rect.top<552){final s=o.text.toPlainText().trim();if(s.isNotEmpty&&s!='\uFFFC'&&first.isEmpty){first=s;final size=o.text.style?.fontSize;if(size!=null)seenSize=size.round();}}}
if(o is RenderImage&&o.hasSize){imgs++;if(o.image!=null&&o.size.height>1){final rect=MatrixUtils.transformRect(o.getTransformTo(null),Offset.zero&o.size);if(rect.bottom>=50&&rect.top<552)painted++;}}
o.visitChildren(walk);}
walk(r);return (first,imgs,painted);}
String label='';int t0=0,first=-1,header=-1,image=-1,blank=0,checks=0,firstFrame=0;bool watching=false;int stamp=0;int vis=0; int tick=0,lateUs=0;int seenSize=0;String gt='';int initialTop=0;int decoded=0;int maxImgs=0;final exact=<int,int>{};
void monitor(Duration d){if(!watching)return;if(first>=0&&image>=0&&label.endsWith('-open'))return;final frame=bind.platformDispatcher.frameData.frameNumber;final elapsed=now()-t0;if(header<0&&find<ArticleHeader>()!=null)header=elapsed;progress??=find<ReadingProgress>();if(progress==null)return;final a=probe();maxImgs=math.max(maxImgs,a.$2);checks++;if(a.$1.isNotEmpty||a.$3>0){if(first==-1){first=elapsed;exact[frame]=t0;firstFrame=frame;vis=a.$3;}}else{blank++;}if(a.$3>0&&image<0)image=elapsed;}
void start(String name){label=name;header=first=image=-1;checks=blank=vis=firstFrame=0;stamp=bind.platformDispatcher.frameData.frameNumber;tick=t0=now();lateUs=maxImgs=seenSize=0;watching=true;}
void finish(){watching=false;lateUs=math.max(lateUs,now()-tick);log('stall $label timerGap=$lateUs visibleFont=$seenSize maxImgs=$maxImgs');final last=bind.platformDispatcher.frameData.frameNumber;marks.add((label,stamp,last));log('view $label head=$header first=$first image=$image frame=$firstFrame blank=$blank/$checks frames=$stamp-$last');}
void summarize(){ for(final frame in frames){final sent=exact[frame.frameNumber];if(sent!=null)log('raster frame=${frame.frameNumber} elapsed=${frame.timestampInMicroseconds(FramePhase.rasterFinish)-sent}');}for(final (name,from,to) in marks){final f=frames.where((e)=>e.frameNumber>from&&e.frameNumber<=to).toList();if(f.isEmpty){log('NOFRAMES $name');continue;}final gaps=<int>[];for(int j=1;j<f.length;j++){final a=f[j-1],b=f[j];final ns=b.timestampInMicroseconds(FramePhase.rasterFinish)-a.timestampInMicroseconds(FramePhase.rasterFinish);if(b.timestampInMicroseconds(FramePhase.vsyncStart)-f.first.timestampInMicroseconds(FramePhase.vsyncStart)<380000)gaps.add(ns);}log('gaps $name first380=${gaps.isEmpty?0:gaps.reduce(math.max)} count=${gaps.length}');final costs=f.map((e)=>math.max(e.buildDuration.inMicroseconds,e.rasterDuration.inMicroseconds)).toList()..sort();final ui=f.map((x)=>x.buildDuration.inMicroseconds).reduce(math.max);final gpu=f.map((x)=>x.rasterDuration.inMicroseconds).reduce(math.max);final slow=f.where((e)=>e.buildDuration.inMicroseconds>33000||e.rasterDuration.inMicroseconds>33000).map((e)=>'${e.frameNumber}:${e.buildDuration.inMilliseconds}/${e.rasterDuration.inMilliseconds}').take(9).join(',');log('stat $name n=${f.length} p95=${costs[(costs.length*.95).ceil()-1]} maxUI=$ui maxRaster=$gpu over16=${costs.where((x)=>x>16667).length} over33=${costs.where((x)=>x>33333).length} over50=${costs.where((x)=>x>50000).length} slow=$slow');}}
Future<void> main() async {
 WidgetsFlutterBinding.ensureInitialized();await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
 try{
 final config=jsonDecode(await get('config.json'));final meta=jsonDecode(await get('meta.json')) as List;chunked=config['chunked']==true;final order=(config['order'] as List).cast<String>();style.value=config['layout'] as int;
 await AppDatabase.initialize();final db=AppDatabase.instance;final today=DateTime.now();
 await db.customStatement('DELETE FROM feed_items');await db.customStatement('DELETE FROM feeds');
 await db.into(db.feeds).insert(FeedsCompanion.insert(id:const Value(1),title:'Layout QA',feedUrl:'https://example.invalid/qa',createdAt:today,updatedAt:today));
 for(final entry in meta){final n=entry['n'];final html=await get('$n.html');if(chunked){final x=now();final parts=await compute(split,html);chunks[html]=parts;log('split $n us=${now()-x} chunks=${parts.length}');}final id=int.parse(n);await db.into(db.feedItems).insert(FeedItemsCompanion.insert(id:Value(id),feedId:1,title:entry['title'],url:entry['url'],summary:const Value('Layout test'),content:Value(html),publishedAt:today.subtract(Duration(minutes:meta.indexOf(entry))),fetchedAt:today,createdAt:today));}
 final c=ProviderContainer(overrides:[readingLayoutProvider.overrideWith((ref){final level=ref.watch(qaLayout);return ReadingLayout(preset:ReadingPreset.values[level]).change(option:LayoutOption.size,value:[3,4,5][level]);})]);runApp(UncontrolledProviderScope(container:c,child:ReederApp(key:key)));await delay(1800); final router=c.read(appRouterProvider); router.go('/timeline/feed_1');await until(()=>open(87015)!=null);await delay(950);
 final v=bind.platformDispatcher.views.first;log('ready ${v.physicalSize} dpr=${v.devicePixelRatio} rate=${v.display.refreshRate} config=$config');bind.addTimingsCallback(frames.addAll);bind.addPersistentFrameCallback(monitor);Timer.periodic(const Duration(milliseconds:10),(_){final x=now();lateUs=math.max(lateUs,x-tick);tick=x;});
 for(final n in order){final id=int.parse(n);style.value=config['layout'] as int;final onTap=open(id);if(onTap==null){log('missing $id');continue;}progress=null;start('$n-open');onTap();await delay(1500);if(first<0)await delay(2300);finish();if(progress==null||first<0)throw StateError('missing article $n');final scroll=progress!.controller;log('extent $n ${scroll.position.maxScrollExtent.round()}');
 if(config['reflow']){start('$n-change');style.value=style.value==0?1:0;await delay(950);finish();}
 final len=((config['lengths']?[n]??config['travel']) as int);start('$n-scroll');watching=false;await scroll.animateTo(len.toDouble(),duration:Duration(milliseconds:len~/(config['speed'] as int? ?? 2)),curve:Curves.linear);finish();log('travel $n pos=${scroll.offset.round()} max=${scroll.position.maxScrollExtent.round()} cache=${PaintingBinding.instance.imageCache.currentSizeBytes}');
 if(config['reflow']){final before=probe().$1;start('$n-slider');for(final i in [0,1,2,1,0,1]){style.value=i;await delay(70);}await delay(880);finish();log('anchor $n pos=${scroll.offset.round()} same=${before==probe().$1}');}
 router.pop();await delay(770);
 }
 if(config['stats']==true){
  await db.customStatement('DELETE FROM usage_totals');
  await db.customStatement("""WITH RECURSIVE days(day) AS (
    VALUES(date('now','localtime','-364 days')) UNION ALL
    SELECT date(day,'+1 day') FROM days WHERE day < date('now','localtime'))
    INSERT INTO usage_totals(scope,feed_id,day,read_ms)
    SELECT 0,1,day,10000 FROM days""");
  c.invalidate(usageProvider); c.invalidate(readingReportProvider);
  final x=now(); final r=await c.read(readingReportProvider(null).future);
  log('query days=${r.streakDays} us=${now()-x}');
  if(r.streakDays!=365)throw StateError('missing daily data');
  for(final group in UsageGroup.values){
   final q=now();final rows=await c.read(usageProvider((null,group)).future);
   log('usage query=${group.name} rows=${rows.length} us=${now()-q}');
  }
  router.go('/usage'); await until(()=>find<UsagePage>()!=null);await delay(1100);
  ScrollPosition? position;
  void visit(Element e){
    if(e is StatefulElement && e.state is ScrollableState){final pos=(e.state as ScrollableState).position;if(pos.hasContentDimensions && pos.maxScrollExtent>10000)position=pos;}
    e.visitChildren(visit);
  }
  visit(key.currentContext! as Element);
  if(position==null)throw StateError('no annual list');
  start('stats-scroll'); watching=false;
  await position!.animateTo(10000,duration:const Duration(seconds:4),curve:Curves.linear);finish();
  log('usage offset=${position!.pixels}');
 }
 if(config['auto']==true){
  await db.customStatement('UPDATE feed_items SET is_read=0 WHERE id=87015');
  c.invalidate(articleListControllerProvider);
  router.go('/timeline/feed_1');await until(()=>open(87015)!=null);await delay(500);
  final onTap=open(87015);if(onTap==null)throw StateError('missing auto article');
  progress=null;start('auto-open');onTap();await delay(1800);finish();
  final scroll=progress!.controller;scroll.jumpTo(0);await delay(250);
  final speed=c.read(autoScrollSpeedProvider);c.read(autoScrollSpeedProvider.notifier).state=1000;
  final state=findState<ReadingProgressState>();if(state==null)throw StateError('missing reading state');
  start('auto-scroll');watching=false;unawaited(state.startAutoScroll());
  await delay(5200);
  final moving=scroll.offset;
  bind.handlePointerEvent(const PointerDownEvent(position: Offset(200,400)));
  bind.handlePointerEvent(const PointerUpEvent(position: Offset(200,400)));
  await delay(120);final paused=scroll.offset;await delay(700);final settled=scroll.offset;
  finish();log('auto moved=$moving paused=$paused drift=${(settled-paused).abs()}');
  state.stopAutoScroll();c.read(autoScrollSpeedProvider.notifier).state=speed;
 }
 await delay(1100);summarize();log('done');
 } catch(e,s){log('FAIL $e $s');}
}
