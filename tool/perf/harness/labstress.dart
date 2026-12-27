import 'dart:async';
import 'dart:io';
import 'dart:ui' show FrameTiming, FramePhase;
import 'package:flutter/rendering.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart' hide ScrollPosition;
import 'package:reeder/core/router/app_router.dart';
import 'package:reeder/data/datasources/local/article_search.dart';
import 'package:reeder/data/models/search_options.dart';
import 'package:reeder/data/repositories/tag_repository.dart';
import 'package:reeder/data/services/article_mutes.dart';
import 'package:reeder/data/services/excerpt_obsidian.dart';
import 'package:reeder/data/services/filter_action_service.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/article_detail/widgets/article_find.dart';
import 'package:reeder/features/article_detail/widgets/reading_progress.dart';
import 'package:reeder/features/article_detail/widgets/reading_shortcuts.dart';
import 'package:reeder/features/excerpts/excerpts.dart';
import 'package:reeder/features/search/search_controller.dart';
import 'package:reeder/features/podcast_player/transcript.dart';
import 'package:reeder/features/podcast_player/transcript_excerpt.dart';
import 'labbase.dart' show find, key, delay, now, until, probe, progress;
void log(String x)=>debugPrintSynchronously('RDSTRESS $x');
void check(bool ok,String s){if(!ok)throw StateError(s);}
final times=<String,List<int>>{};
Future<T> bench<T>(String name,FutureOr<T> Function() work)async{
 final t=now(); final result=await work(); final elapsed=now()-t;
 (times[name]??=[]).add(elapsed);return result;
}
final frames=<FrameTiming>[];
Future<void> track(String name,Future<void> Function() work) async {
 await delay(1100); frames.clear();final begin=now();await work();await delay(1150);frames.removeWhere((f)=>f.timestampInMicroseconds(FramePhase.vsyncStart)<begin);
 final costs=frames.map((f)=>f.buildDuration>f.rasterDuration?f.buildDuration.inMicroseconds:f.rasterDuration.inMicroseconds).toList()..sort();
 if(costs.isNotEmpty)log('frame $name n=${costs.length} p95=${costs[(costs.length*.95).ceil()-1]} max=${costs.last} over33=${costs.where((x)=>x>33333).length}');
}
void report(){for(final entry in times.entries){final l=entry.value..sort();log('us ${entry.key} n=${l.length} median=${l[l.length~/2]} p95=${l[(l.length*.95).ceil()-1]} max=${l.last}');}times.clear();}
Future<void> main()async{
 WidgetsFlutterBinding.ensureInitialized();await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
 try{
 await AppDatabase.initialize();final db=AppDatabase.instance;final today=DateTime.now();
 final pkg=Directory.systemTemp.path;check(pkg.contains('stress26'),'not stress sandbox $pkg');
 for(final table in ['tagged_items','feed_items','feeds','filters','home_entries','excerpts']){await db.customStatement('DELETE FROM $table');}
 for(var i=1;i<=10;i++){await db.into(db.feeds).insert(FeedsCompanion.insert(id:Value(i),title:'Bench $i',feedUrl:'https://test.invalid/$i',createdAt:today,updatedAt:today));}
 final long=List.generate(30,(i)=>'<h2>Section $i</h2>'+List.generate(20,(j)=>'<p>Needle $i-$j ${'Testing long paragraphs. '*6}</p>').join()).join();
 Future<void> seed(int first,int n)async{
 for(int block=first;block<first+n;block+=250){await db.batch((batch){for(var i=block;i<block+250;i++){
 batch.insert(db.feedItems,FeedItemsCompanion.insert(id:Value(i),feedId:1+(i-1)%10,title:'Article $i ${i%5==0?'selectedtoken':''}',url:'https://test.invalid/item/$i',summary:Value('Summary $i'),content:Value(i==10000?long:'<p>Needle ${'Lorem ipsum dolorum. '*28}</p>'),publishedAt:today.subtract(Duration(seconds:11000-i)),fetchedAt:today,createdAt:today));
 }});}
 }
 log('start');await bench('seed10k',()=>seed(1,10000));final index=ArticleSearch(db);
 Future<void> fill()async{while(await index.indexBatch()){}check(await index.pendingCount()==0,'index');}
 await bench('index10k',fill);report();
 final filter=await db.into(db.filters).insert(FiltersCompanion.insert(name:'tagging',includeKeywords:const Value('["selectedtoken"]'),createdAt:today,updatedAt:today));
 final saved=await db.into(db.filters).insert(FiltersCompanion.insert(name:'search',savedSearch:Value(const SavedSearch('Needle',SearchOptions()).encode()),createdAt:today,updatedAt:today));
 final c=ProviderContainer();runApp(UncontrolledProviderScope(container:c,child:ReederApp(key:key)));await delay(1600);final router=c.read(appRouterProvider);WidgetsBinding.instance.addTimingsCallback(frames.addAll);
 final actions=FilterActionService();final criteria=await (db.select(db.filters)..where((t)=>t.id.equals(filter))).getSingle();
 for(var i=0;i<3;i++){final v=await bench('preview10k',()=>actions.previewMatches(accountId:null,criteria:criteria));check(v.matchCount==2000,'preview ${v.matchCount}');}
 await actions.saveConfig(accountId:null,filterId:filter,enabled:true,tagIds:[],addToLater:true);
 await seed(10001,1000);final total=await bench('apply1k',()=>actions.runPending(accountId:null));check(total==200,'applied $total');
 for(var i=0;i<5;i++){check(await bench('retry1k',()=>actions.runPending(accountId:null))==0,'retry');}
 final later=await TagRepository(db:db).getLaterTag(accountId:null);final tags=await db.select(db.taggedItems).get();check(tags.length==200 && tags.every((t)=>t.tagId==later?.id&&t.itemId>10000&&t.itemId%5==0),'tags');await fill();report();
 await db.batch((batch){for(var i=0;i<200;i++){batch.insert(db.homeEntries,HomeEntriesCompanion.insert(scope:0,name:'mute:keyword:unused$i:${today.add(const Duration(days:1)).millisecondsSinceEpoch}'));}});
 for(int i=1;i<=9;i++){await ArticleMuteStore.muteSource(null,i,const Duration(days:1));}
 for(final id in ['all','filter_$saved']){
 final p=articleListControllerProvider(id);final sub=c.listen(p,(_,__){});await until(()=>c.read(p).hasValue||c.read(p).hasError);final controller=c.read(p.notifier);
 await bench('$id-reload',()=>controller.reload());for(var i=0;i<20;i++){await bench('$id-page',()=>controller.loadMore());}
 final items=c.read(p).requireValue.items;check(items.length==630&&items.indexed.every((pair)=>pair.$2.id==11000-pair.$1*10),'mute $id ${items.length}');sub.close();report();}
 final search=c.read(searchControllerProvider.notifier);await bench('searchFirst',()=>search.search('Needle'));
 for(int i=0;i<110;i++){await bench('searchMore',()=>search.loadMore());}
 final results=c.read(searchControllerProvider);check(!results.hasMore&&results.results.length==11000&&results.results.indexed.every((p)=>p.$2.id==11000-p.$1),'search ${results.results.length}');report();
 await db.customStatement("INSERT INTO excerpts(scope,article_id,title,source,url,quote,context,note,reader,saved_ms) SELECT 0,id,title,'QA',url,summary,'','PRIVATE_X',0,id FROM feed_items WHERE id<=1000");
 final entries=await bench('excerpts1k',()=>c.read(excerptsProvider((null,null)).future));check(entries.length==1000,'excerpts');
 final dir=await Directory.systemTemp.createTemp('stress');const exporter=ExcerptObsidianExporter();Future<ObsidianExportResult> exportNow()=>exporter.export(directoryPath:dir.path,scope:0,entries:entries);
 final out=await bench('export1k',exportNow);check(out.appended==1000,'fresh');final md=File(out.path);final raw=await md.readAsString();check(!raw.contains('PRIVATE_X')&&raw.contains('Article 1000'),'privacy');await md.writeAsString('HANDWRITTEN',mode:FileMode.append);
 for(var i=0;i<10;i++){check((await bench('reexport',exportNow)).appended==0,'duplicate');}check(await md.readAsString()=='${raw}HANDWRITTEN','changed');await dir.delete(recursive:true);report();
 String ts(int i)=>'${(i~/60).toString().padLeft(2,'0')}:${(i%60).toString().padLeft(2,'0')}.000';final vtt='WEBVTT\n\n'+List.generate(3000,(i)=>'${ts(i)} --> ${ts(i+1)}\nSentence $i').join('\n\n');
 for(int i=0;i<5;i++){final cues=await bench('parseVTT3k',()=>parseTranscript(vtt));final payload=await bench('range1k',()=>transcriptRangePayload(cues,const TranscriptRangeSelection(start:1000,end:1999)));check(payload?.startSecond==1000&&payload?.endSecond==2000&&payload?.quote.split('\n').length==1000,'cues');}report();
 await track('excerpts-open',()async{router.go('/excerpts');await delay(1300);});await track('excerpts-scroll',()async{ScrollPosition? pos;void visit(Element e){if(e is StatefulElement&&e.state is ScrollableState){final p=(e.state as ScrollableState).position;if(p.hasContentDimensions&&p.maxScrollExtent>30000)pos=p;}e.visitChildren(visit);}visit(key.currentContext! as Element);check(pos!=null,'no excerpts list');await pos!.animateTo(30000,duration:const Duration(seconds:5),curve:Curves.linear);check(pos!.pixels>=29990,'scroll');});
 router.go('/timeline/feed_10');await delay(850);
 await track('find-open',()async{router.push('/timeline/feed_10/article/10000',extra:{'findText':'Needle'});await until(()=>find<ArticleFindBar>()?.sections.length==30);await delay(900);});
 progress=find<ReadingProgress>();final bar=find<ArticleFindBar>()!;check(bar.matches.count==600,'hits ${bar.matches.count}');
 await track('find-move',()async{for(var i=0;i<30;i++){final b=find<ArticleFindBar>()!;await bench('hit-move',()=>b.onMove(1));await delay(150);}await delay(700);});
 check(bar.matches.index==30,'moves');log('moved pos=${progress!.controller.offset} first=${probe().$1.padRight(12).substring(0,12)}');report();
 bool visible(int i){bool found=false;void scan(RenderObject o){if(o is RenderParagraph && o.hasSize && o.text.toPlainText().contains('Needle $i-0 ')){final r=MatrixUtils.transformRect(o.getTransformTo(null),Offset.zero&o.size);if(r.top+12>=144&&r.top+12<635)found=true;}o.visitChildren(scan);}scan(progress!.bodyKey.currentContext!.findRenderObject()!);return found;}
 await track('find-section',()async{for(final i in [29,0,20,5,14]){final b=find<ArticleFindBar>()!;final t=now();b.onSection!(b.sections[i]);await delay(60);while(!visible(i)&&now()-t<4800000){await delay(32);}final first=now()-t;await delay(950);log('section $i hit=${b.matches.index} pos=${progress!.controller.offset.toInt()} visible=${probe().$1.padRight(16).substring(0,16)} elapsed=$first targetVisible=${visible(i)}');check(b.matches.index==i*20,'section');}});
 find<ArticleFindBar>()!.onClose();await delay(1100);final scroll=progress!.controller;scroll.jumpTo(0);await delay(500);
 await track('shortcuts',()async{for(var i=0;i<60;i++){final w=find<ReadingShortcuts>()!;final before=scroll.offset;if(i<30){w.onForward!(false);}else{w.onBackward();}await delay(100);check(i<30?scroll.offset>before:scroll.offset<before,'step $i ${scroll.offset} $before');}});log('steps=60 offset=${scroll.offset}');log('done');
 }catch(e,s){report();log('FAIL $e $s');}
}
