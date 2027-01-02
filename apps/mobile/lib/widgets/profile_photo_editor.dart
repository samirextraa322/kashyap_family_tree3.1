import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../services/families.dart';
import '../theme/app_theme.dart';
import 'heritage.dart';
import 'look/arch_frame.dart';
import 'look/app_icon.dart';

class ProfilePhotoEditor extends StatefulWidget {
  final GenealogyApiService api;
  final String? initialAsset;
  final String? familyId;
  final bool readOnly;
  final bool friendly;
  final String? displayName;
  final VoidCallback? onLater;
  const ProfilePhotoEditor({
    super.key,
    required this.api,
    this.initialAsset,
    this.familyId,
    this.readOnly = false,
    this.friendly = false,
    this.displayName,
    this.onLater,
  });
  @override
  State<ProfilePhotoEditor> createState() => _ProfilePhotoEditorState();
}
class _ProfilePhotoEditorState extends State<ProfilePhotoEditor> {
  static const channel=MethodChannel('kashyap/chat_attachments');
  Future<FamilyOperation>? _familySource;
  String? _owner, _asset, _mime, _encoded, _errorKey;
  String _status = '';
  bool _busy = false;
  Uint8List? _thumbnail;
  ui.Image? _preview;
  Timer? _timer;
  int _generation = 0;
  Map<String, int> _crop = {'left': 0, 'top': 0, 'width': 10000, 'height': 10000};
  String _errorMessage(BuildContext context, String key) {
    final copy = context.launchText;
    switch (key) {
      case 'unavailable':
        return copy(ne: 'फोटो उपलब्ध छैन', en: 'Photo unavailable');
      case 'signIn':
        return copy(ne: 'साइन इन गर्नुहोस्', en: 'Sign in first');
      case 'invalidImage':
        return copy(
            ne: 'मान्य JPEG, PNG वा WebP छान्नुहोस्',
            en: 'Choose a valid JPEG, PNG or WebP');
      case 'uploadFailed':
        return copy(
            ne: 'फोटो सुरक्षित भएन। पुनः प्रयास गर्नुहोस्',
            en: 'Photo upload failed; retry');
      case 'removeFailed':
        return copy(ne: 'फोटो हटाउन सकिएन', en: 'Could not remove photo');
      case 'retryFailed':
        return copy(ne: 'पुनः प्रयास असफल भयो', en: 'Retry unavailable');
      default:
        return key;
    }
  }
  @override void initState(){super.initState();final family = widget.familyId;if (family != null) {_familySource = widget.api.withFamily(family, () async => widget.api.captureFamily());}_owner=widget.api.chatAccountId;_asset=widget.initialAsset;if(_asset!=null){unawaited(_check());}}
  @override void didUpdateWidget(ProfilePhotoEditor old){super.didUpdateWidget(old);if(old.initialAsset!=widget.initialAsset){_asset=widget.initialAsset;_thumbnail=null;_timer?.cancel();if(_asset!=null){unawaited(_check());}}}
  bool _current(int generation)=>mounted&&generation==_generation&&_owner!=null&&widget.api.chatAccountId==_owner;
  @override void dispose(){_generation++;_timer?.cancel();_preview?.dispose();super.dispose();}
  Future<void> _check() async {
    final generation=_generation,asset=_asset,owner=_owner;if(asset==null||owner==null){return;}
    try{
      final result=await widget.api.profilePhotoRequest('/media/$asset/processing',owner);
      if(!_current(generation)||_asset!=asset){return;}
      setState(()=>_status=result['status'] as String);
      if(_status=='READY'){
        final response=await widget.api.downloadProfilePhoto(asset,owner);
        if(_current(generation)&&_asset==asset){setState(()=>_thumbnail=response.bodyBytes);}
      }else if(_status=='PENDING'){_timer?.cancel();_timer=Timer(const Duration(seconds:3),()=>unawaited(_check()));}
    }catch(error){if(_current(generation)){setState(()=>_errorKey='unavailable');}}
  }
  Future<void> _choose() async {
    final generation=++_generation;final nextOwner=widget.api.chatAccountId;
    if(nextOwner!=_owner){_asset=null;_thumbnail=null;_encoded=null;final previous=_preview;_preview=null;WidgetsBinding.instance.addPostFrameCallback((_){previous?.dispose();});}
    _owner=nextOwner;
    if(_owner==null){setState(()=>_errorKey='signIn');return;}
    setState((){_busy=true;_errorKey=null;});ui.Image? decoded;
    try{
      final file=await channel.invokeMapMethod<String,dynamic>('pickProfile');
      if(!_current(generation)||file==null){return;}
      final mime=file['mimeType'],encoded=file['dataBase64'];
      if(!['image/jpeg','image/png','image/webp'].contains(mime)||encoded is! String||encoded.length>13981016){throw const FormatException('Choose an image up to 10 MB');}
      final bytes=base64Decode(encoded);if(bytes.length>10*1024*1024){throw const FormatException('Image too large');}
      final buffer=await ui.ImmutableBuffer.fromUint8List(bytes);
      try{
        final descriptor=await ui.ImageDescriptor.encoded(buffer);
        try{
          if(descriptor.width>8192||descriptor.height>8192||descriptor.width*descriptor.height>20000000){throw const FormatException('Image dimensions exceed the limit');}
          final scale=math.min(1.0,math.min(512/descriptor.width,512/descriptor.height));
          final codec=await descriptor.instantiateCodec(targetWidth:math.max(1,(descriptor.width*scale).round()),targetHeight:math.max(1,(descriptor.height*scale).round()));
          try{decoded=(await codec.getNextFrame()).image;}finally{codec.dispose();}
        }finally{descriptor.dispose();}
      }finally{buffer.dispose();}
      if(!_current(generation)){decoded.dispose();return;}
      final previous=_preview;
      setState((){_preview=decoded;_mime=mime as String;_encoded=encoded;_crop={'left':0,'top':0,'width':10000,'height':10000};});
      WidgetsBinding.instance.addPostFrameCallback((_){previous?.dispose();});
    }catch(error){decoded?.dispose();if(_current(generation)){setState(()=>_errorKey='invalidImage');}}
    finally{if(_current(generation)){setState(()=>_busy=false);}}
  }
  Future<void> _upload() async {
    final generation=_generation,owner=_owner;if(owner==null||_encoded==null||_busy){return;}
    setState((){_busy=true;_errorKey=null;});
    try{
      final payload = <String, dynamic>{'mimeType':_mime,'dataBase64':_encoded,'crop':_crop};
      final family = widget.familyId;
      if (family != null) {
        final source = await _familySource!;
        await source.run(() => widget.api.requestJson('/families/$family/picture', method: 'POST', data: payload));
        await loadMyFamilies(widget.api);
        if (mounted && _current(generation)) { Navigator.maybePop(context); }
        return;
      }
      final result=await widget.api.profilePhotoRequest('/photo',owner,method:'POST',data:payload);
      if(!_current(generation)){return;}
      final previous=_preview;
      setState((){_asset=result['assetId'] as String;_status='PENDING';_preview=null;_encoded=null;_thumbnail=null;});
      WidgetsBinding.instance.addPostFrameCallback((_){previous?.dispose();});
      unawaited(_check());
    }catch(error){if(_current(generation)){setState(()=>_errorKey='uploadFailed');}}
    finally{if(_current(generation)){setState(()=>_busy=false);}}
  }
  Future<void> _remove() async {
    final generation=_generation,owner=_owner;if(owner==null){return;}
    setState(()=>_busy=true);
    try{final result=await widget.api.profilePhotoRequest('/photo',owner,method:'DELETE');if(_current(generation)){_timer?.cancel();setState((){_asset=null;_thumbnail=null;_status=result['retainedForEvidence']==true?'RETAINED_EVIDENCE':'';});}}
    catch(error){if(_current(generation)){setState(()=>_errorKey='removeFailed');}}
    finally{if(_current(generation)){setState(()=>_busy=false);}}
  }
  Future<void> _retry() async {final generation=_generation,owner=_owner,asset=_asset;if(owner==null||asset==null){return;}try{await widget.api.profilePhotoRequest('/media/$asset/retry',owner,method:'POST');if(_current(generation)){setState((){_errorKey=null;_status='PENDING';});unawaited(_check());}}catch(error){if(_current(generation)){setState(()=>_errorKey='retryFailed');}}}
  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    if (_owner != widget.api.chatAccountId) {
      return Text(copy(ne: 'खाता बदलिएको छ', en: 'Account changed'));
    }
    final fallbackName = widget.displayName?.trim().isNotEmpty == true
        ? widget.displayName!.trim()
        : copy(ne: 'क', en: 'A');
    final imageProvider =
        _thumbnail == null ? null : MemoryImage(_thumbnail!);
    if (widget.readOnly) {
      return HeritageAvatar(
        name: fallbackName,
        size: 88,
        photo: imageProvider,
      );
    }
    final statusText = _status == 'PENDING'
        ? copy(ne: 'फोटो तयार हुँदैछ', en: 'Processing photo')
        : _status == 'FAILED'
            ? copy(ne: 'फोटो तयार भएन', en: 'Processing failed')
            : _status == 'READY'
                ? copy(ne: 'फोटो तयार छ', en: 'Photo ready')
                : _status == 'RETAINED_EVIDENCE'
                    ? copy(
                        ne: 'प्रमाणका लागि राखिएको छ',
                        en: 'Retained as evidence',
                      )
                    : _status;
    if (widget.friendly) {
      return _buildFriendlyEditor(
        context,
        fallbackName: fallbackName,
        imageProvider: imageProvider,
        statusText: statusText,
      );
    }
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.colors.stone,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            copy(ne: 'प्रोफाइल फोटो', en: 'Profile photo'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            copy(
              ne: 'तपाईंको प्रोफाइल हेर्न पाउनेले यो फोटो पनि देख्छन्।',
              en: 'Anyone who can see your profile can see this photo.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              HeritageAvatar(
                name: fallbackName,
                size: 72,
                photo: imageProvider,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_status.isNotEmpty)
                      Text(
                        statusText,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    if (_errorKey != null)
                      Text(
                        _errorMessage(context, _errorKey!),
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: context.colors.accent),
                      ),
                    OutlinedButton(
                      key: const Key('choose-profile-photo'),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: context.colors.surface,
                      ),
                      onPressed: _busy ? null : _choose,
                      child: Text(
                        copy(ne: 'फोटो छान्नुहोस्', en: 'Choose photo'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_preview != null) ..._buildCropControls(context),
          if (_asset != null)
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: _busy ? null : _remove,
                  child: Text(
                    copy(ne: 'फोटो हटाउनुहोस्', en: 'Remove photo'),
                  ),
                ),
                if (_status == 'FAILED' ||
                    _status == 'NOT_SCHEDULED' ||
                    _errorKey != null)
                  TextButton(style: context.redWords, 
                    onPressed: _busy ? null : _retry,
                    child: Text(
                      copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry processing'),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildFriendlyEditor(
    BuildContext context, {
    required String fallbackName,
    required ImageProvider? imageProvider,
    required String statusText,
  }) {
    final copy = context.launchText;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.colors.stone,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: RoundFrame(
              size: 128,
              child: HeritageAvatar(
                name: fallbackName,
                size: 128,
                photo: imageProvider,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            copy(ne: 'आफ्नो फोटो थप्नुहोस्', en: 'Add your photo'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            copy(
              ne: 'परिवारले तपाईंलाई सजिलै चिन्न सक्नेछन्। यो पछि पनि थप्न सकिन्छ।',
              en: 'So family can recognise you easily. You can also do this later.',
            ),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (_status.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              statusText,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: _status == 'FAILED'
                        ? context.colors.accent
                        : context.colors.muted,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ],
          if (_errorKey != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorMessage(context, _errorKey!),
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: context.colors.accent),
            ),
          ],
          const SizedBox(height: 14),
          FilledButton(
            key: const Key('choose-profile-photo'),
            style: FilledButton.styleFrom(
              backgroundColor: context.colors.softPeach,
              foregroundColor: context.colors.accent,
              minimumSize: const Size.fromHeight(50),
            ),
            onPressed: _busy ? null : _choose,
            child: Text(
              copy(ne: 'मेरो फोटो राख्नुहोस्', en: 'Add my photo'),
            ),
          ),
          if (widget.onLater != null && _preview == null) ...[
            const SizedBox(height: 4),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: context.colors.muted,
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: _busy ? null : widget.onLater,
              child: Text(copy(ne: 'पछि', en: 'Later')),
            ),
          ],
          if (_preview != null) ..._buildCropControls(context),
          if (_asset != null)
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _busy ? null : _remove,
                  child: Text(
                    copy(ne: 'फोटो हटाउनुहोस्', en: 'Remove photo'),
                  ),
                ),
                if (_status == 'FAILED' ||
                    _status == 'NOT_SCHEDULED' ||
                    _errorKey != null)
                  TextButton(style: context.redWords, 
                    onPressed: _busy ? null : _retry,
                    child: Text(
                      copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry processing'),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  List<Widget> _buildCropControls(BuildContext context) {
    final copy = context.launchText;
    return [
      const SizedBox(height: 12),
      Center(child: _cropPreview(_preview!)),
      const SizedBox(height: 8),
      Text(
        copy(
          ne: 'फ्रेम सार्नुहोस् वा कुनाहरू तान्नुहोस्',
          en: 'Drag the frame or its corners',
        ),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          TextButton(style: context.redWords, 
            onPressed: _busy
                ? null
                : () => setState(() {
                      _crop = {
                        'left': 0,
                        'top': 0,
                        'width': 10000,
                        'height': 10000,
                      };
                    }),
            child: Text(copy(ne: 'पूरै फोटो', en: 'Reset crop')),
          ),
          TextButton(style: context.redWords, 
            key: const Key('save-profile-photo'),
            onPressed: _busy ? null : _upload,
            child: Text(
              copy(
                ne: 'काटेर सुरक्षित गर्नुहोस्',
                en: 'Save cropped photo',
              ),
            ),
          ),
          TextButton(
            onPressed: _busy
                ? null
                : () {
                    final previous = _preview;
                    setState(() {
                      _preview = null;
                      _encoded = null;
                    });
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      previous?.dispose();
                    });
                  },
            child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel')),
          ),
        ],
      ),
    ];
  }
  Widget _cropPreview(ui.Image image) => LayoutBuilder(builder: (context, constraints) {
    final scale=math.min(math.min(constraints.maxWidth, 300)/image.width, 300/image.height);
    final width=image.width*scale, height=image.height*scale;
    final left=_crop['left']!*width/10000, top=_crop['top']!*height/10000;
    final right=left+_crop['width']!*width/10000;
    final bottom=top+_crop['height']!*height/10000;
    return SizedBox(
      width:width,height:height,child:Stack(clipBehavior:Clip.none,children:[
        Positioned.fill(child:RawImage(image:image,fit:BoxFit.fill)),
        Positioned.fill(child:IgnorePointer(child:CustomPaint(
          painter:_CropShade(Rect.fromLTRB(left,top,right,bottom))))),
        Positioned.fromRect(rect:Rect.fromLTRB(left,top,right,bottom),
          child:GestureDetector(key:const Key('photo-crop-frame'),
            behavior:HitTestBehavior.opaque,onPanUpdate:_busy?null:(event)=>
              _adjustCrop(event.delta,width,height,0,0),
            child:DecoratedBox(decoration:BoxDecoration(border:Border.all(color:Colors.white,width:2))))),
        for(final x in [-1,1])
          for(final y in [-1,1])
            Positioned(left:(x<0?left:right).clamp(16,math.max(16,width-16)).toDouble()-16,
              top:(y<0?top:bottom).clamp(16,math.max(16,height-16)).toDouble()-16,
              child:GestureDetector(key:ValueKey('photo-crop-corner-$x-$y'),
                behavior:HitTestBehavior.opaque,onPanUpdate:_busy?null:(event)=>
                  _adjustCrop(event.delta,width,height,x,y),
                child:const SizedBox(width:32,height:32,
                  child:Center(child:AppIcon(AppGlyph.record,color:Colors.white,size:15))))),
      ]),
    );
  });

  void _adjustCrop(Offset delta,double width,double height,int x,int y) {
    final dx=(delta.dx/width*10000).round(), dy=(delta.dy/height*10000).round();
    var left=_crop['left']!, top=_crop['top']!;
    var right=left+_crop['width']!, bottom=top+_crop['height']!;
    if(x==0){
      final moveX=dx.clamp(-left,10000-right).toInt(), moveY=dy.clamp(-top,10000-bottom).toInt();
      left+=moveX;right+=moveX;top+=moveY;bottom+=moveY;
    }else{
      if(x<0){left=(left+dx).clamp(0,right-100).toInt();}
      else{right=(right+dx).clamp(left+100,10000).toInt();}
      if(y<0){top=(top+dy).clamp(0,bottom-100).toInt();}
      else{bottom=(bottom+dy).clamp(top+100,10000).toInt();}
    }
    setState(()=>_crop={'left':left,'top':top,'width':right-left,'height':bottom-top});
  }

}

class _CropShade extends CustomPainter {
  const _CropShade(this.frame);
  final Rect frame;

  @override
  void paint(Canvas canvas, Size size) {
    final shade = Path()..fillType = PathFillType.evenOdd;
    shade.addRect(Offset.zero & size);
    shade.addRect(frame);
    canvas.drawPath(shade, Paint()..color = Colors.black45);
  }

  @override
  bool shouldRepaint(_CropShade oldDelegate) => oldDelegate.frame != frame;
}
