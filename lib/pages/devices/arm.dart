// import 'package:auto_route/auto_route.dart';

import 'package:flutter/material.dart';
import 'package:robotic_arm_app/cubit/toolPath_cubit.dart';
import 'package:robotic_arm_app/types/motions.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:three_js/three_js.dart' as three;
import 'package:three_js_helpers/three_js_helpers.dart';
import 'package:flutter/services.dart';
import 'package:robotic_arm_app/utils/bezierX2Y.dart';
import 'package:robotic_arm_app/pages/devices/motor/motorLogCubit.dart';
import 'package:robotic_arm_app/cubit/ble_cubit.dart';
import 'package:robotic_arm_app/cubit/motions_cubit.dart';
import 'package:robotic_arm_app/cubit/joints_cubit.dart';
import 'package:robotic_arm_app/cubit/motor_state_cubit.dart';
import 'package:robotic_arm_app/cubit/ik_cubit.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
// import 'package:three_js_objects/three_js_objects.dart';
import 'package:three_js_transform_controls/three_js_transform_controls.dart';
import 'package:vector_math/vector_math_64.dart' as vector_math;
import 'dart:typed_data';

import 'package:robotic_arm_app/utils/km_pieper.dart';
// import 'package:robotic_arm_app/utils/km_pieper_user.dart';
// import 'package:robotic_arm_app/utils/RNEA.dart';
import 'package:robotic_arm_app/utils/RNEA_gemini.dart';

final robotRNEA = PieperRobotRNEA();

class SplineObj {
  final three.CatmullRomCurve3 curve;
  final three.Line line;

  SplineObj({required this.curve, required this.line});
}

class ArmPage extends StatefulWidget {
  const ArmPage({super.key});

  @override
  FlutterGameState createState() => FlutterGameState();
}

class FlutterGameState extends State<ArmPage> {
  late three.ThreeJS threeJs;
  late JointsCubit jointsCubit;
  late MotorStateCubit motorStateCubit;
  late MotionsCubit motionsCubit;
  late BleCubit bleCubit;
  late MotorLogCubit motorLogCubit;
  late IKCubit ikCubit;
  late ToolPathCubit toolPathCubit;

  late RunTimeWorkSpace rt;
  // '准备中'阶段需要记录初始位置，以便计算回到第一帧位置时的过渡值计算
  late List preparingInitPosition;

  // 路径设置功能的变量（spline）
  late three.Object3D zeroWrapper;
  List<three.Object3D> nodesHelpers = [];
  List<three.Vector3> nodesSpline = [
    three.Vector3(0.1, 0.1, 0.1),
    three.Vector3(0.1, 0.1, 0.2),
    three.Vector3(0.1, 0.1, 0.3),
    three.Vector3(0.1, 0.1, 0.4),
  ];
  late TransformControls nodeCtrol;
  // 线段
  // late List<three.CatmullRomCurve3> splines;
  late List<SplineObj> splineObjs;
  three.Vector3 tempPoint = three.Vector3();
  // ignore: constant_identifier_names
  static const int ARC_SEGMENTS = 200;

  late three.Raycaster raycaster;

  /// z参数用来判断是否取消，当它为1时，在空白地方点击时，取消attach
  late three.Vector3 onDownPosition;

  @override
  void initState() {
    super.initState();
    threeJs = three.ThreeJS(
      onSetupComplete: () {
        setState(() {});
      },
      setup: setup,
    );

    // 在这里安全获取 context 相关的依赖
    jointsCubit = BlocProvider.of<JointsCubit>(context);
    motorStateCubit = BlocProvider.of<MotorStateCubit>(context);
    motionsCubit = BlocProvider.of<MotionsCubit>(context);
    motorLogCubit = BlocProvider.of<MotorLogCubit>(context);
    bleCubit = BlocProvider.of<BleCubit>(context);
    ikCubit = BlocProvider.of<IKCubit>(context);
    toolPathCubit = BlocProvider.of<ToolPathCubit>(context);

    rt = RunTimeWorkSpace(curMotion: motionsCubit.state.currentMotion);

    raycaster = three.Raycaster();
    raycaster.params["Points"]["threshold"] = 0.5;
    splineObjs = [];
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    rt = RunTimeWorkSpace(curMotion: motionsCubit.state.currentMotion);
    print("---didChangeDependencies---");
    if (motionsCubit.state.currentMotion?.nodes != null) {
      // 发生变化时，更改objects的位置和姿态
      List<List<double>> nodes = motionsCubit.state.currentMotion?.nodes ?? [];
      Iterable<List<double>> newNodes = nodes.map(
        (innerList) => List<double>.from(innerList),
      );
      toolPathCubit.setState(tempPoses: newNodes.toList());

      List<three.Vector3> tempNodesPosition = [];

      ///  赋值姿态 并 更新线段（CatmullRomCurve3）
      for (int i = 0; i < nodes.length; i++) {
        nodesHelpers[i].matrixAutoUpdate = true;
        final temp = three.Matrix4().copyFromArray(nodes[i]);
        temp.decompose(
          nodesHelpers[i].position,
          nodesHelpers[i].quaternion,
          nodesHelpers[i].scale,
        );
        nodesHelpers[i].updateMatrix();
        // nodesSpline[i] = three.Vector3.copy(nodesHelpers[i].position);
        tempNodesPosition.add(nodesHelpers[i].position);
        if (motionsCubit.state.status == MotionStatus.designPath) {
          nodesHelpers[i].visible = false;
        }
      }
      nodesSpline = List.from(tempNodesPosition);
      // initSpLines(nodesSpline, zeroWrapper);
      updateSplines(splineObjs, tempPoint);
    }
  }

  @override
  void dispose() {
    super.dispose();
    threeJs.dispose();
    three.loading.clear();
    joystick?.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    // if (nodesHelpers.isNotEmpty &&
    //     nodesHelpers[0].visible &&
    //     motionsCubit.state.status == MotionStatus.designPath) {
    //   for (int i = 0; i < nodesHelpers.length; i++) {
    //     nodesHelpers[i].visible = false;
    //   }
    // }

    return Listener(
      // 对应 Web 的 mousemove
      onPointerMove: (PointerMoveEvent event) {},
      onPointerDown: (event) {
        // 非idle状态无法拖动，后续需要改成非编辑路径状态无法拖动
        // if (motionsCubit.state.status != MotionStatus.idle) {
        //   return;
        // }
        // 1. 获取 3D 画布所在的 RenderBox
        final RenderBox? box = context.findRenderObject() as RenderBox?;
        if (box == null) return;

        // 2. 将“全局点击位置”转换为“相对于 3D 画布内部”的本地坐标
        // 这样无论上方有 AppBar 还是状态栏，localOffset.dy 都会从画布顶端 0 开始算
        final localOffset = box.globalToLocal(event.position);

        // 3. 计算 NDC，确保使用的是 box 自身的尺寸
        double x = (localOffset.dx / box.size.width) * 2 - 1;
        double y = -(localOffset.dy / box.size.height) * 2 + 1;

        onDownPosition = three.Vector3(x, y, 0);

        print("修正后的 NDC: $x, $y");

        // 2. 更新射线
        // raycaster.setFromCamera(three.Vector2(x, y), threeJs.camera);
        raycaster.setFromCamera(three.Vector2(x, y), threeJs.camera);

        // 3. 判定命中
        final intersects = raycaster.intersectObjects(nodesHelpers, false);
        print("检测列表长度: ${nodesHelpers.length}, ");
        // if (intersects.isNotEmpty &&
        //     motionsCubit.state.status == MotionStatus.idle) {
        if (intersects.isNotEmpty) {
          // 命中节点，切换到移动模式
          nodeCtrol.attach(intersects[0].object);
          onDownPosition.z = 1;
        }
      },
      onPointerUp: (event) {
        // 1. 获取 3D 画布所在的 RenderBox
        final RenderBox? box = context.findRenderObject() as RenderBox?;
        if (box == null) return;

        // 2. 将“全局点击位置”转换为“相对于 3D 画布内部”的本地坐标
        // 这样无论上方有 AppBar 还是状态栏，localOffset.dy 都会从画布顶端 0 开始算
        final localOffset = box.globalToLocal(event.position);

        double x = (localOffset.dx / box.size.width) * 2 - 1;
        double y = -(localOffset.dy / box.size.height) * 2 + 1;
        print(
          "鼠标抬起: ${onDownPosition.x - x < 0.001} --- ${onDownPosition.y - y < 0.001}",
        );

        if (onDownPosition.x - x < 0.001 &&
            onDownPosition.y - y < 0.001 &&
            onDownPosition.z == 0) {
          nodeCtrol.detach();
        }
      },

      child: BlocListener<MotionsCubit, MotionsState>(
        listener: (context, state) {
          if (state.status == MotionStatus.designPath ||
              motionsCubit.state.currentMotion?.nodes != null) {
            for (int i = 0; i < nodesHelpers.length; i++) {
              setState(() {
                nodesHelpers[i].visible = true;
              });
            }
            for (int i = 0; i < splineObjs.length; i++) {
              setState(() {
                splineObjs[i].line.visible = true;
              });
            }
          } else {
            for (int i = 0; i < nodesHelpers.length; i++) {
              setState(() {
                nodesHelpers[i].visible = false;
              });
            }
            for (int i = 0; i < splineObjs.length; i++) {
              setState(() {
                splineObjs[i].line.visible = false;
              });
            }
          }

          // if (yourTargetObject == null) return;

          // // ========== 1. 更新位姿 ==========
          // yourTargetObject!.position.setFrom(state.pose.position);
          // yourTargetObject!.quaternion.setFrom(state.pose.quaternion);

          // // ========== 2. 更新显示/隐藏 ==========
          // yourTargetObject!.visible = state.isVisible;

          // // ========== 3. 其他你想更的都能写 ==========
        },
        child: isCurrent
            ? FocusScope(
                // 当不可见时禁止请求焦点，进一步避免抢焦点
                canRequestFocus: true,
                child: threeJs.build(),
              )
            : FocusScope(
                // 当不可见时禁止请求焦点，进一步避免抢焦点
                canRequestFocus: false,
                child: threeJs.build(),
              ),
      ),
    );
  }

  Map<LogicalKeyboardKey, bool> keyStates = {
    LogicalKeyboardKey.space: false,
    LogicalKeyboardKey.arrowUp: false,
    LogicalKeyboardKey.arrowLeft: false,
    LogicalKeyboardKey.arrowDown: false,
    LogicalKeyboardKey.arrowRight: false,
  };

  double gravity = 30;
  int stepsPerFrame = 5;
  three.Joystick? joystick; // 手柄

  Future<void> setup() async {
    threeJs.camera = three.PerspectiveCamera(
      70,
      threeJs.width / threeJs.height,
      0.001,
      20,
    );
    threeJs.camera.position.setValues(1.6, 0.5, 0);
    threeJs.scene = three.Scene();
    // init();

    // final gridHelper = GridHelper(5, 5, 0x888888, 0x444444);
    // final gridHelper = GridHelper(2, 2, 0xffffff, 0xffffff);
    // threeJs.scene.add(gridHelper);

    final axesHelper = AxesHelper(1);
    threeJs.scene.add(axesHelper);

    // // 创建 Sky 对象
    // final sky = Sky.create();
    // // 设置天空的缩放比例
    // sky.scale.setScalar(45000);
    // // 将 Sky 添加到场景中
    // threeJs.scene.add(sky);
    // // 配置天空的属性
    // final uniforms = sky.material!.uniforms;

    // // 设置大气参数
    // uniforms['turbidity']['value'] = 10.0; // 浑浊度
    // uniforms['rayleigh']['value'] = 2.0; // 瑞利散射系数
    // uniforms['mieCoefficient']['value'] = 0.005; // 米散射系数
    // uniforms['mieDirectionalG']['value'] = 0.8; // 米散射方向性

    // // 设置太阳的位置
    // final sunPosition = three.Vector3(100, 10, -50);
    // uniforms['sunPosition']['value'] = sunPosition;

    // final geometry = three.PlaneGeometry(100, 100); // 创建一个 1000x1000 的平面
    // final options = WaterOptions(
    //   color: 0x00BFFF, // 水的颜色
    //   scale: 4.0, // 水面波纹的缩放比例
    //   flowSpeed: 0.02, // 水流速度
    //   reflectivity: 0.5, // 反射率
    // );
    // final water = Water(geometry, options);
    // water.rotation.x = -math.pi / 2; // 将水面旋转为水平面
    // water.position.y = -0.5;
    // threeJs.scene.add(water);

    final directionalLight = three.DirectionalLight(0xffffff, 0.5);
    directionalLight.position.setValues(100, 10, -50);
    threeJs.scene.add(directionalLight);

    final directionalLight1 = three.DirectionalLight(0xffffff, 0.5);
    directionalLight1.position.setValues(-100, -10, 50);
    threeJs.scene.add(directionalLight1);

    final ambientLight = three.AmbientLight(0xffffff, 0.6);
    threeJs.scene.add(ambientLight);

    // final pointLight = three.PointLight(0xffffff, 0.5, 0, 0);

    // pointLight.position.setValues(10, 10, 10);

    // threeJs.scene.add(pointLight);
    threeJs.scene.add(ambientLight);
    // threeJs.scene.add(threeJs.camera);

    // threeJs.camera.lookAt(threeJs.scene.position);

    final orbitControle = three.OrbitControls(
      threeJs.camera,
      threeJs.globalKey,
    );
    orbitControle.update();

    zeroWrapper = three.Object3D();
    zeroWrapper.position.y = 0;
    threeJs.scene.add(zeroWrapper);
    // var zero = await addGltfAsset('zero.glb', 'zero');
    var zero = await addGltfAsset('link_0.glb', 'zero');
    // zeroWrapper.add(AxesHelper(0.2));
    // 世界坐标默认是y up，在此旋转改为z up
    zeroWrapper.rotation.x = -math.pi / 2;

    var oneWrapper = three.Object3D();
    // oneWrapper.position.z = 0.091;
    // oneWrapper.position.z = 0.0522;
    oneWrapper.position.z = 0.107;
    threeJs.scene.add(oneWrapper);
    // oneWrapper.add(AxesHelper(0.5));
    var one = await addGltfAsset('link_1.glb', 'one');

    var twoWrapper = three.Object3D();
    // twoWrapper.position.z = 0.05;
    // twoWrapper.position.y = -0.067;
    // twoWrapper.rotateX(math.pi / 2);
    twoWrapper.position.z = 0.0;
    twoWrapper.position.y = -0.0;
    twoWrapper.rotateX(math.pi / 2);
    threeJs.scene.add(twoWrapper);
    twoWrapper.add(AxesHelper(0.5));
    var two = await addGltfAsset('link_2.glb', 'two');

    var threeWrapper = three.Object3D();
    threeWrapper.position.x = 0;
    threeWrapper.position.y = 0.165;
    threeJs.scene.add(threeWrapper);
    threeWrapper.add(AxesHelper(0.5));
    var threeGltf = await addGltfAsset('link_3.glb', 'three');

    var fourWrapper = three.Object3D();
    fourWrapper.position.y = 0.182;
    fourWrapper.rotateX(-math.pi / 2);
    threeJs.scene.add(fourWrapper);
    fourWrapper.add(AxesHelper(0.1));
    var four = await addGltfAsset('link_4.glb', 'four');

    var fiveWrapper = three.Object3D();
    fiveWrapper.rotateX(math.pi / 2);
    threeJs.scene.add(fiveWrapper);
    fiveWrapper.add(AxesHelper(0.1));
    var five = await addGltfAsset('link_5.glb', 'five');

    var sixWrapper = three.Object3D();
    // sixWrapper.position.y = 0.085;
    sixWrapper.position.y = 0.108;

    sixWrapper.rotateX(-math.pi / 2);
    threeJs.scene.add(sixWrapper);
    sixWrapper.add(AxesHelper(0.1));
    var six = await addGltfAsset('link_6.glb', 'six');

    final sphere = three.SphereGeometry(0.347);
    final sphereMaterial = three.MeshBasicMaterial({
      three.MaterialProperty.color: 0xffffff,
      three.MaterialProperty.transparent: true, // 必须开启！否则不生效
      three.MaterialProperty.opacity: 0.2, // 半透明
      three.MaterialProperty.depthWrite: false,
    });
    final reachableSphere = three.Mesh(sphere, sphereMaterial);
    threeJs.scene.add(reachableSphere);
    reachableSphere.position = three.Vector3(0, 0.107, 0);

    // 类似web的requestAniamtionFrame
    threeJs.addAnimationEvent((dt) {
      // splineObjs.curve
      // t = dt.time / time .clamp(0.0, 1.0);
      // splineObjs[0].curve.getPoint(0.1, tempPoint);
      // 计算关节逆解角度

      //这里添加动画效果
      if (motionsCubit.state.status == MotionStatus.goToZero) {
        if (rt.elapsedTime == 0.0) {
          preparingInitPosition = List.from([
            jointsCubit.state.joint1,
            jointsCubit.state.joint2,
            jointsCubit.state.joint3,
            jointsCubit.state.joint4,
            jointsCubit.state.joint5,
            jointsCubit.state.joint6,
          ]);
          for (int i = 0; i < 6; i++) {
            rt.deltaDeg[i] = 0.0 - preparingInitPosition[i];

            rt.result[i * 2] = 0.0;
            rt.result[i * 2 + 1] = (rt.deltaDeg[i] / 180 * math.pi / 2.0).abs();
          }

          bleCubit.sendMsg(rt.result);

          // 如果当前的动作位置和目标位置完全一致，则直接切换到ready状态
          bool allZero = rt.deltaDeg.every((deg) => deg.abs() < 0.001);
          if (allZero) {
            motionsCubit.updateStatus(MotionStatus.idle);
            return;
          }
        }
        // 将机械臂姿态移动到第一帧位置
        rt.elapsedTime += dt;
        // 直接是等比例速度移动到第一帧位置, 过渡时间为3秒
        double progress = (rt.elapsedTime) / 3.0;

        if (progress >= 1.0) {
          for (int j = 0; j < 6; j++) {
            jointsCubit.setSingleJoint('joint${j + 1}', 0.0);
          }
          // 准备完成，切换到ready状态
          motionsCubit.updateStatus(MotionStatus.idle);
          rt.elapsedTime = 0.0;
        } else {
          for (int j = 0; j < 6; j++) {
            double deg = rt.deltaDeg[j] * progress + preparingInitPosition[j];
            jointsCubit.setSingleJoint('joint${j + 1}', deg);
            // jointsCubit.setSingleJoint(
            //   'joint${j + 1}',
            //   deg.clamp(-145.0, 145.0),
            // );
            // // 第二个关节
            // if (j == 1) {
            //   jointsCubit.setSingleJoint(
            //     'joint${j + 1}',
            //     deg.clamp(-90.0, 90.0),
            //   );
            // }
          }
        }

        // print('gotozero: $progress, --- ');
      } else if (motionsCubit.state.status == MotionStatus.preparing) {
        print('---准备动作中');
        if (rt.elapsedTime == 0.0) {
          // 目标关节位置在于动作的第一帧
          /// 从ai 应用动作 跳转到此页面不会出发生命周期，所以在此手动初始化。需要优化:将其放到生命周期里
          rt = RunTimeWorkSpace(curMotion: motionsCubit.state.currentMotion);

          ///---------------------
          /// 关键帧时末端路径时候。将第一帧的位置设置为当前帧
          /// 1. 先求出第一点位置的关节角度逆解
          if (motionsCubit.state.currentMotion?.nodes != null) {
            List<List<double>> allSolutions = KmPieper.ik(
              threeMat2mat(nodesHelpers[0].matrix),
              null,
            );

            if (allSolutions.isEmpty) {
              rt.curKeyframe = Keyframe(
                positions: [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
                time: 0,
              );
              print('---逆解无解---');
              return;
            }
            // print("allSolutions");
            List<double> goodOneSol = allSolutions[0];
            bool finded = false;
            for (int i = 0; i < allSolutions.length; i++) {
              // 优先获取轴在上方的解
              if (!finded && allSolutions[i][2] < 0) {
                goodOneSol = allSolutions[i];
                finded = true;
              }
              print("逆解：${allSolutions[i]}");
            }
            ikCubit.setPreJointsRad(goodOneSol);
            List<double> tempSol = goodOneSol
                .map((item) => item * 180 / math.pi)
                .toList();
            tempSol[1] = -tempSol[1];
            tempSol[2] = -tempSol[2];
            tempSol[4] = -tempSol[4];

            print("选中的解： $tempSol");
            rt.curKeyframe = Keyframe(positions: tempSol, time: 0);

            // return;
          } else {
            rt.curKeyframe = rt.keyframeList[0];
          }

          ///-----------------------特殊处理结束------------

          // rt.curKeyframe = rt.keyframeList[0];

          preparingInitPosition = [
            jointsCubit.state.joint1,
            jointsCubit.state.joint2,
            jointsCubit.state.joint3,
            jointsCubit.state.joint4,
            jointsCubit.state.joint5,
            jointsCubit.state.joint6,
          ];

          for (int i = 0; i < rt.curKeyframe!.positions.length; i++) {
            rt.deltaDeg[i] =
                rt.curKeyframe!.positions[i] - preparingInitPosition[i];

            // double deltaTime = rt.curKeyframe!.time - rt.preKeyframe!.time;
            // 因为是初始化，所以将匀速位置和速度直接发送给单片机
            rt.result[i * 2] = (rt.curKeyframe!.positions[i] / 180 * math.pi);
            rt.result[i * 2 + 1] = (rt.deltaDeg[i] / 3.0 / 180 * math.pi).abs();
          }
          bleCubit.sendMsg(rt.result);
          print('---准备动作中，目标位置差值: ${rt.deltaDeg}');
          print('-- currentPositions $preparingInitPosition');

          // 如果当前的动作位置和目标位置完全一致，则直接切换到ready状态
          bool allZero = rt.deltaDeg.every((deg) => deg.abs() < 0.01);
          if (allZero) {
            motionsCubit.updateStatus(MotionStatus.ready);
            return;
          }
        }
        // 将机械臂姿态移动到第一帧位置
        rt.elapsedTime += dt;
        // 直接是等比例速度移动到第一帧位置, 过渡时间为3秒
        double progress = (rt.elapsedTime) / 3.0;

        // 最后一帧有溢出的可能性，比如progress = 1.0079999999999987,
        if (progress >= 1.0) {
          for (int j = 0; j < rt.curKeyframe!.positions.length; j++) {
            double deg = rt.deltaDeg[j] * 1 + preparingInitPosition[j];
            jointsCubit.setSingleJoint('joint${j + 1}', deg);
            // jointsCubit.setSingleJoint(
            //   'joint${j + 1}',
            //   deg.clamp(-145.0, 145.0),
            // );
            // // 第二个关节
            // if (j == 1) {
            //   jointsCubit.setSingleJoint(
            //     'joint${j + 1}',
            //     deg.clamp(-90.0, 90.0),
            //   );
            // }
          }
          // 准备完成，切换到ready状态
          motionsCubit.updateStatus(MotionStatus.ready);
          rt.elapsedTime = 0.0;
        } else {
          for (int j = 0; j < rt.curKeyframe!.positions.length; j++) {
            double deg = rt.deltaDeg[j] * progress + preparingInitPosition[j];
            jointsCubit.setSingleJoint('joint${j + 1}', deg);
            // jointsCubit.setSingleJoint(
            //   'joint${j + 1}',
            //   deg.clamp(-145.0, 145.0),
            // );
            // // 第二个关节
            // if (j == 1) {
            //   jointsCubit.setSingleJoint(
            //     'joint${j + 1}',
            //     deg.clamp(-90.0, 90.0),
            //   );
            // }
          }
        }
      } else if (motionsCubit.state.status == MotionStatus.running) {
        // print('---运行动画${rt.len}');
        rt.elapsedTime += dt;

        /// ---------------- 路径逆解动作 开始 ------------
        if (motionsCubit.state.currentMotion?.nodes != null) {
          double sumRuntime = motionsCubit.state.currentMotion?.time ?? 5.0;

          /// 获取t
          double x = (rt.elapsedTime / sumRuntime).clamp(0, 1);
          final timingFunc =
              motionsCubit.state.currentMotion?.timingFunc ?? "0.3,0.3,0.6,0.6";
          final tfArr = timingFunc.split(",");
          // final y = bezierXToY(t , [Offset(tfArr[0]),tfArr[1]], p2)
          final t = bezierXToY(
            x,
            [double.parse(tfArr[0]), double.parse(tfArr[1])],
            [double.parse(tfArr[2]), double.parse(tfArr[3])],
          ).clamp(0.0, 1.0);

          /// 获取catCullRoom的曲线点
          splineObjs[0].curve.getPoint(t, tempPoint);
          print('---tempPoint: $tempPoint');

          final q = getOrientationAt(
            t,
            nodesHelpers.map((item) => item.quaternion).toList(),
          );

          final scale = three.Vector3(1, 1, 1);

          // 2. 组合成 Matrix4
          final targetMatrix = three.Matrix4();
          targetMatrix.compose(tempPoint, q, scale);

          List<double> curJointsRad =
              [
                jointsCubit.state.joint1,
                -jointsCubit.state.joint2 + 90,
                -jointsCubit.state.joint3 - 90,
                jointsCubit.state.joint4,
                -jointsCubit.state.joint5,
                jointsCubit.state.joint6,
              ].map((item) {
                return item * math.pi / 180;
              }).toList();

          List<List<double>> allSolutions = KmPieper.ik(
            threeMat2mat(targetMatrix),
            curJointsRad,
          );
          List<double> goodOneSol = KmPieper.getBestSolution(
            allSolutions,
            ikCubit.state.preJointsRad,
          );
          // goodOneSol[1] = (goodOneSol[1] - math.pi / 2);
          // goodOneSol[2] = goodOneSol[2] + math.pi / 2;

          ikCubit.setPreJointsRad(List<double>.from(goodOneSol));

          // print("allSolutions");
          // for (int i = 0; i < allSolutions.length; i++) {
          //   print("逆解：${allSolutions[i]}");
          // }

          if (allSolutions.isEmpty) {
            if (t >= 1.0) {
              motionsCubit.updateStatus(MotionStatus.prepare);
              rt.elapsedTime = 0.0;
            }
            return;
          }

          // List<double> tempSol = allSolutions[0]
          List<double> tempSol = goodOneSol
              .map((item) => item * 180 / math.pi)
              .toList();
          tempSol[1] = -tempSol[1];
          tempSol[2] = -tempSol[2];
          tempSol[4] = -tempSol[4];

          // jointsCubit.setSingleJoint('joint${j + 1}', deg);

          print("选中的解： $tempSol");
          // rt.curKeyframe = Keyframe(positions: tempSol, time: 0);

          for (int i = 0; i < tempSol.length; i++) {
            jointsCubit.setSingleJoint('joint${i + 1}', tempSol[i]);
          }

          if (t >= 1.0) {
            // motionsCubit.updateStatus(MotionStatus.finished);
            motionsCubit.updateStatus(MotionStatus.prepare);
            rt.elapsedTime = 0.0;
          }
          return;
        }

        /// ---------------- 路径逆解动作 结束 ------------

        /// 如歌当前关键帧的指针 大于 关键帧列表的最大下标值，则直接结束
        if (rt.keyframeCursor >= rt.len) {
          motionsCubit.updateStatus(MotionStatus.prepare);
          rt.elapsedTime = 0;
          rt.keyframeCursor = 0;

          // 结束时将剩余的指令抽帧发出
          combinPostion(rt.results, bleCubit);
          rt.results.clear();
          rt.curSize = 0;
          return;
        }

        /// 关键帧数量要大于等于2帧
        if (rt.len > 1) {
          /// 判断是否有当前关键帧, 没有的话：初始化赋值
          if (rt.curKeyframe == null) {
            rt.curKeyframe = rt.keyframeList[rt.keyframeCursor];
            rt.preKeyframe = rt.keyframeList[rt.keyframeCursor];
          }

          void computedPotionsDelta() {
            /// 计算位置差
            for (int i = 0; i < rt.curKeyframe!.positions.length; i++) {
              rt.deltaDeg[i] =
                  rt.curKeyframe!.positions[i] - rt.preKeyframe!.positions[i];

              rt.result[i * 2] = (rt.curKeyframe!.positions[i] / 180 * math.pi);
              rt.result[i * 2 + 1] =
                  (rt.deltaDeg[i] / rt.deltaTime / 180 * math.pi).abs();
            }
            return;
          }

          /// 如果当前的经历时间大于当前关键帧的时间，则需要赋值下一个关键帧
          if (rt.elapsedTime >= rt.curKeyframe!.markerTimeEnd) {
            rt.keyframeCursor += 1;

            /// 切换关键帧可能导致方向变化，会影响计算，所以直接存储的帧直接计算并发送
            combinPostion(rt.results, bleCubit);
            rt.results.clear();
            rt.curSize = 0;

            /// 超出关键帧数量。直接结束
            if (rt.keyframeCursor >= rt.len) {
              motionsCubit.updateStatus(MotionStatus.prepare);
              rt.elapsedTime = 0;
              rt.keyframeCursor = 0;
              return;
            }
            rt.curKeyframe = rt.keyframeList[rt.keyframeCursor];
            rt.preKeyframe = rt.keyframeList[rt.keyframeCursor - 1];
            rt.deltaTime = rt.curKeyframe!.time;
            rt.repeatCount = 0;

            computedPotionsDelta();

            bleCubit.sendMsg(rt.result);

            /// 获取控制点
            rt.controlPoints = timingFuncToDoubleList(
              rt.curKeyframe!.timingFunction,
            );

            // 缓存缓存帧
            if (rt.curKeyframe!.repeatCount > 0) {
              rt.cacheKeyframe = Keyframe(
                name: 'cache',
                positions: List.from(
                  rt.keyframeList[rt.keyframeCursor - 1].positions,
                ),
                time: rt.keyframeList[rt.keyframeCursor].time,
                timingFunction:
                    rt.keyframeList[rt.keyframeCursor].timingFunction,
                repeatCount: rt.keyframeList[rt.keyframeCursor].repeatCount,
                markerTimeStart:
                    rt.keyframeList[rt.keyframeCursor].markerTimeStart,
                markerTimeEnd: rt.keyframeList[rt.keyframeCursor].markerTimeEnd,
              );
            } else {
              rt.cacheKeyframe = null;
            }
          }

          /// 新功能： 需要考虑重复次数的问题。A帧-》B帧，如果B帧的重复次数为2（意思是执行b帧的次数），
          /// 第0次： A帧-》B帧， 第1次： B帧-》A帧 =〉B帧  总流程为 A帧-》B帧-》A帧-》B帧
          /// 这其中的间隔时间是按B帧的时间来计算。
          /// 1，2 ； 2，1 ；1，2
          /// 当运行时间大于当前关键的起始时间+运行时间（这是正常运行的）
          /// 大于这个时间的话，就是开始重复运行的阶段
          if (rt.elapsedTime >=
              rt.curKeyframe!.markerTimeStart + rt.curKeyframe!.time) {
            double localElapsedTime =
                rt.elapsedTime -
                rt.curKeyframe!.markerTimeStart -
                rt.curKeyframe!.time;
            //关键： 计算repeatCount和赋值preKeyframe和curKeyframe
            if (localElapsedTime > rt.curKeyframe!.time * 2 * rt.repeatCount) {
              rt.repeatCount += 0.5;

              if (rt.repeatCount % 1 == 0) {
                rt.preKeyframe = rt.cacheKeyframe;
                rt.curKeyframe = rt.keyframeList[rt.keyframeCursor];
              } else {
                rt.preKeyframe = rt.keyframeList[rt.keyframeCursor];
                rt.curKeyframe = rt.cacheKeyframe;
              }

              computedPotionsDelta();
            }
          }

          /// 重复次数时，切换关键帧
          /// 在此虚拟一个关键帧：用来存储前一帧的位置信息和当前帧的其他信息。
          /// 在此做判断，如歌要执行repeatCount时候，在此将preKeyframe切换成cacheKeyframe。

          /// 接下来要计算当前时刻的位置
          /// 第一步： 获取当前时的时间 在 总时间 里的百分几
          /// repeatTime用来计算重复次数耗费的时间
          /// processTime是当前帧已运行的时间。除以运行时间的话，就是时间进度t了
          double repeatTime = 0.0;
          double processTime = rt.elapsedTime - rt.curKeyframe!.markerTimeStart;
          if (rt.repeatCount > 0) {
            rt.curKeyframe;
            repeatTime = rt.repeatCount * rt.curKeyframe!.time * 2;
            processTime -= repeatTime;
          }

          double t = processTime / rt.curKeyframe!.time;
          t = t.clamp(0, 1);

          /// 获取t时间时对应的y值
          double? ratio = bezierXToY(
            t,
            [rt.controlPoints[0], rt.controlPoints[1]],
            [rt.controlPoints[2], rt.controlPoints[3]],
          );

          /// 6个关节
          for (int i = 0; i < 6; i++) {
            /// 此处可能有bug，比如关键帧的children如果不是必须6帧（待校验），可能会导致赋值bug
            // 当前位置是基于上一帧的位置的增量
            double curDeg =
                rt.deltaDeg[i] * ratio + rt.preKeyframe!.positions[i];
            jointsCubit.setSingleJoint('joint${i + 1}', curDeg);

            /// 位置： 单片机需要 i *2 是位置，  边界值为-145.0, 145.0
            // rt.result[i * 2] = (curDeg / 180 * math.pi).clamp(-145.0/ 180 * math.pi, 145.0/ 180 * math.pi);
            // 尝试：不再计算中间位置（因为运行起来会有卡顿的感觉，就是电机停一下，再运动）
            // 所以，将最终关键帧位置直接赋值
            rt.result[i * 2] = rt.curKeyframe!.positions[i] / 180 * math.pi;

            /// 速度（弧度/s）： delta距离 / delta时间 = 速度 边界值为0.0, 15.0
            rt.result[i * 2 + 1] =
                ((rt.deltaDeg[i] * ratio - rt.deltaDeg[i] * rt.preRatio) /
                        dt /
                        180 *
                        math.pi)
                    .abs();
          }

          // print('位置指令: ${rt.result}');

          /// 由于发送指令太快会导致指令积压，造成动作严重延迟
          /// 所以在此做抽帧操作，比如将10个帧抽离合并成一个帧发送
          rt.results.add(List.from(rt.result));
          rt.curSize += 1;

          /// 滑动窗口思想
          if (rt.curSize == rt.windowSize) {
            combinPostion(rt.results, bleCubit);
            rt.results.clear();
            rt.curSize = 0;
            // print('rt.results长度: ${rt.results.length}');
          }

          rt.preRatio = ratio;
        }
      } else {
        if (motionsCubit.state.status == MotionStatus.prepare ||
            motionsCubit.state.status == MotionStatus.ready) {
          rt.elapsedTime = 0;
        }
      }
    });

    // 圆形平面
    // final planeGeo = three.CircleGeometry(radius: 0.8, segments: 64);
    // planeGeo.rotateX(-math.pi / 2);
    // final planeMat = three.MeshBasicMaterial({
    //   three.MaterialProperty.color: 0xaaaaaa, // 灰色地面
    //   three.MaterialProperty.transparent: true, // 必须开启！否则不生效
    //   three.MaterialProperty.opacity: 0.5, // 半透明
    //   three.MaterialProperty.depthWrite: false,
    // });
    // final plane = three.Mesh(planeGeo, planeMat);
    // plane.position.y = -0.0; // 高度
    // plane.receiveShadow = true;
    // threeJs.scene.add(plane);

    /// 添加网格
    // final grid = GridHelper(1.6, 16, 0xfff, 0xfff);
    // grid.position.y = -0.09;
    // // GridHelper 自带材质，必须这样设置
    // (grid.material as three.Material).transparent = true;
    // (grid.material as three.Material).opacity = 0.25;
    // threeJs.scene.add(grid);

    final polarGrid = PolarGridHelper(
      0.8,
      18,
      36,
      64,
      three.Color.fromHex64(0x444444),
      three.Color.fromHex64(0x888888),
    );
    // polarGrid.position.y = -0.1 + 0.000001;
    polarGrid.position.y = -0.0 + 0.000001;
    // 如果你想让它平铺在地板上（XZ平面）
    polarGrid.rotation.x = 0; // 默认就是平铺的，除非你的坐标系是 Y-up 且需要翻转
    // polarGrid
    threeJs.scene.add(polarGrid);

    // final splineHelperObjects = [];
    // three.Vector3 point = three.Vector3();

    // /// 射线
    // final raycaster = three.Raycaster();
    // final pointer = three.Vector2();
    // final onUpPostion = three.Vector2();
    // final onDownPosition = three.Vector2();

    // final nodeTransformContrel;

    // const ARC_SRGMENT = 0.2;
    // final splines = {};

    nodeCtrol = TransformControls(threeJs.camera, threeJs.globalKey);
    nodeCtrol.size = 0.4;
    nodeCtrol.addEventListener("change", (event) {});
    nodeCtrol.addEventListener("dragging-changed", (event) {
      // if (motionsCubit.state.status != MotionStatus.idle) {
      //   return;
      // }
      orbitControle.enabled = !event.value;

      const double maxRange = 0.347; // a2 = 0.165;d4 = 0.182;
      final center = three.Vector3(0, 0, 0.107); // double d1 = 0.107;
      final obj = nodeCtrol.object;
      if (obj == null) return;

      double distance = obj.position.distanceTo(center);

      if (distance > maxRange) {
        // 计算方向向量并缩放到最大半径
        // 在很多版本的 three_js Dart 封装中，multiplyScalar 被重命名为 scale。
        obj.position.sub(center).normalize().scale(maxRange).add(center);
      }
      updateSplines(splineObjs, tempPoint);
      setCubitPose();
    });
    threeJs.scene.add(nodeCtrol);

    nodeCtrol.addEventListener("objectChange", (event) {
      // updateSplineOutline();
      // updateSplines(splineObjs, tempPoint);
    });

    for (int i = 0; i < nodesSpline.length; i++) {
      addSplineObject(
        position: nodesSpline[i],
        mountNode: zeroWrapper,
        helpers: nodesHelpers,
      );
      print("--nodesHelpers: $nodesHelpers");
    }

    initSpLines(nodesSpline, zeroWrapper);
    updateSplines(splineObjs, tempPoint);
    setCubitPose();

    // nodesHelpers.
    // nodeCtrol.attach(nodesHelpers[0]);

    // 2. 创建曲线
    // 注意：即使只有两个点，也必须放在 List 中
    // final curve = three.CatmullRomCurve3. ([nodesSpline[0], nodesSpline[2]]);
    // final curve = three.CatmullRomCurve3(
    //   points: [
    //     three.Vector3(-10, 0, 10),
    //     three.Vector3(-5, 5, 5),
    //     three.Vector3(0, 0, 0),
    //     three.Vector3(5, -5, 5),
    //     three.Vector3(10, 0, 10),
    //   ],
    // );
    // final curve = three.CatmullRomCurve3(points: nodesSpline);
    // // 3. 获取插值点用于显示 (例如 20 个点)
    // var points = curve.getPoints(20);

    // // 4. 创建几何体并显示
    // final geometry3 = three.BufferGeometry().setFromPoints(points);
    // final material3 = three.LineBasicMaterial({
    //   three.MaterialProperty.color: 0xff0000,
    // });
    // final line = three.Line(geometry3, material3);
    // // threeJs.scene.add(line);
    // zeroWrapper.add(line);

    threeJs.renderer?.autoClear = false;

    // 用来渲染正解位置姿态
    var fkGeo = three.BoxGeometry(0.1, 0.04, 0.02);
    var fkMaterial = three.MeshBasicMaterial({
      // color: 0x00ff00,
      // wireframe: false // 实体，不是线框
    });
    var fkCube = three.Mesh(fkGeo, fkMaterial);
    // zeroWrapper.add(fkCube);

    /// 逆解
    final fkR = KmPieper.fk([0.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
    // final fkR = KmPieperUser.fk([0.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
    print('fkr: ${[0.0, 0.0, 0.0, 0.0, 0.0, 0.0]}');

    List<double> curJointsRad = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0].map((item) {
      return item * math.pi / 180;
    }).toList();

    List<List<double>> solutionsRad = KmPieper.ik(
      fkR.transformation,
      curJointsRad,
    );

    List<double> sol = KmPieper.getBestSolution(solutionsRad, curJointsRad);
    print(
      "bestSol: ${sol.map((e) => double.parse((e * 180 / math.pi).toStringAsFixed(4))).toList()}",
    );

    /// 计算力矩
    // final solver = ArmDynamicsSolver();
    // 1. 关节角度 currentQ (rad) -> 对应角度 [0°, 90°, -90°, 0°, 0°, 0°]
    List<double> currentQ = [
      0.0,
      math.pi / 2, // 1.5707963267948966 rad
      -math.pi / 2, // -1.5707963267948966 rad
      0.0,
      0.0,
      0.0,
    ];

    // 2. 角速度 currentDq (rad/s) 与 角加速度 currentDdq (rad/s^2) 均为 0
    List<double> currentDq = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    List<double> currentDdq = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];

    // 3. 求解静态力矩
    // List<double> jointTorques = solver.computeTorques(
    //   currentQ,
    //   currentDq,
    //   currentDdq,
    // );
    // List<double> jointTorques = computeRNEA(currentQ, currentDq, currentDdq);
    List<double> jointTorques = robotRNEA.computeDynamics(
      currentQ,
      currentDq,
      currentDdq,
    );
    print(
      "---关节 1-6 理论力矩: ${jointTorques.map((e) {
        return double.parse(e.toStringAsFixed(4));
      })}",
    );

    void render() {
      threeJs.addAnimationEvent((dt) {
        nodeCtrol.mode = ikCubit.state.dragPose.mode;
        // control.mode = ikCubit.state.dragPose.mode;

        zeroWrapper.add(zero?.scene);
        zeroWrapper.add(oneWrapper);

        oneWrapper.add(one?.scene);
        oneWrapper.add(twoWrapper);

        twoWrapper.add(two?.scene);
        twoWrapper.add(threeWrapper);

        threeWrapper.add(threeGltf?.scene);
        threeWrapper.add(fourWrapper);

        fourWrapper.add(four?.scene);
        fourWrapper.add(fiveWrapper);

        fiveWrapper.add(five?.scene);
        fiveWrapper.add(sixWrapper);

        sixWrapper.add(six?.scene);

        oneWrapper.rotation.z = (jointsCubit.state.joint1 * math.pi) / 180;
        twoWrapper.rotation.z = -(jointsCubit.state.joint2 * math.pi) / 180;
        threeWrapper.rotation.z = -(jointsCubit.state.joint3 * math.pi) / 180;
        fourWrapper.rotation.z = (jointsCubit.state.joint4 * math.pi) / 180;
        fiveWrapper.rotation.z = -(jointsCubit.state.joint5 * math.pi) / 180;
        sixWrapper.rotation.z = (jointsCubit.state.joint6 * math.pi) / 180;

        // final fkResult = KmPieperUser.fk([
        final fkResult = KmPieper.fk([
          jointsCubit.state.joint1,
          -jointsCubit.state.joint2,
          -jointsCubit.state.joint3,
          jointsCubit.state.joint4,
          -jointsCubit.state.joint5,
          jointsCubit.state.joint6,
        ]);

        // print("fkResult: $fkResult");
        fkCube.position = three.Vector3(
          fkResult.position.x,
          fkResult.position.y,
          fkResult.position.z,
        );
        fkCube.quaternion.set(
          fkResult.quaternion.x,
          fkResult.quaternion.y,
          fkResult.quaternion.z,
          fkResult.quaternion.w,
        );

        List<double> currentQ =
            [
              jointsCubit.state.joint1,
              -jointsCubit.state.joint2,
              -jointsCubit.state.joint3,
              jointsCubit.state.joint4,
              -jointsCubit.state.joint5,
              jointsCubit.state.joint6,
            ].map((e) {
              return e * math.pi / 180;
            }).toList();

        currentQ[1] = currentQ[1] + math.pi / 2;
        currentQ[2] = currentQ[2] - math.pi / 2;

        // print("---currentQ: $currentQ");

        List<double> currentDq = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
        List<double> currentDdq = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];

        // 求解各关节估计力矩 (N·m)
        // List<double> jointTorques = solver.computeTorques(
        //   currentQ,
        //   currentDq,
        //   currentDdq,
        // );
        // List<double> jointTorques = computeRNEA(
        //   currentQ,
        //   currentDq,
        //   currentDdq,
        // );

        List<double> jointTorques = robotRNEA.computeDynamics(
          currentQ,
          currentDq,
          currentDdq,
        );
        motorStateCubit.setTs(jointTorques);

        // KmPieper.ik(threeMat2mat(fkCube.matrix));
        // List<List<double>> allSolutions =
        // KmPieper.ik(threeMat2mat(fkCube.matrix));

        // List<double> goodOneSol = RobotKm.getBestSolution(
        //   allSolutions,
        //   ikCubit.state.preJointsRad,
        // );

        threeJs.renderer?.render(threeJs.scene, threeJs.camera);
      });
    }

    render();
  }

  // spline功能 添加节点对象
  three.Object3D addSplineObject({
    three.Vector3? position,
    three.Object3D? mountNode,
    List? helpers,
  }) {
    // final nodeGometry = three.BoxGeometry(0.03, 0.03, 0.03);
    final nodeGometry = three.BoxGeometry(0.05, 0.05, 0.05);
    // final nodeGometry = three.BoxGeometry(0.1, 0.1, 0.1);
    final material = three.MeshLambertMaterial({
      three.MaterialProperty.color: three.Color.fromHex64(0xfa00f1),
    });

    three.Object3D object = three.Mesh(nodeGometry, material);
    if (position != null) {
      object.position = position;
    } else {
      object.position.x = math.Random().nextDouble() * 1.6 - 0.9;
      object.position.y = math.Random().nextDouble() * 1.6 - 0.9;
      object.position.z = math.Random().nextDouble() * 0.8;
    }

    object.castShadow = true;
    object.receiveShadow = true;

    object.add(AxesHelper(0.1));

    if (mountNode != null) {
      mountNode.add(object);
    }
    // threeJs.scene.add(object);
    if (helpers != null) {
      // 只在设计路径和运行路径动作时才展示
      // splineObjs[i].line.visible = false;
      object.visible = false;
      helpers.add(object);
    }

    return object;
  }

  /// 将spline对象添加列表中，以便渲染和更新
  void initSpLines(List<three.Vector3> nodesSpline, three.Object3D wrapper) {
    three.BufferGeometry geometry = three.BufferGeometry();
    geometry.setAttribute(
      three.Attribute.position,
      three.Float32BufferAttribute(three.Float32Array(ARC_SEGMENTS * 3), 3),
    );

    three.CatmullRomCurve3 curve = three.CatmullRomCurve3(points: nodesSpline);
    curve.curveType = 'catmullrom';
    final line = three.Line(
      geometry.clone(),
      three.LineBasicMaterial({
        three.MaterialProperty.color: 0xff0000,
        three.MaterialProperty.opacity: 0.35,
      }),
    );
    line.castShadow = true;
    splineObjs.add(SplineObj(curve: curve, line: line));

    three.CatmullRomCurve3 curvecCntripetal = three.CatmullRomCurve3(
      points: nodesSpline,
    );
    curvecCntripetal.curveType = 'centripetal';
    final lineCentripetal = three.Line(
      geometry.clone(),
      three.LineBasicMaterial({
        three.MaterialProperty.color: 0x00ff00,
        three.MaterialProperty.opacity: 0.35,
      }),
    );
    lineCentripetal.castShadow = true;
    splineObjs.add(SplineObj(curve: curvecCntripetal, line: lineCentripetal));

    three.CatmullRomCurve3 curveChordal = three.CatmullRomCurve3(
      points: nodesSpline,
    );
    curvecCntripetal.curveType = 'chordal';
    final lineChordal = three.Line(
      geometry.clone(),
      three.LineBasicMaterial({
        three.MaterialProperty.color: 0x0000ff,
        three.MaterialProperty.opacity: 0.35,
      }),
    );
    lineChordal.castShadow = true;
    splineObjs.add(SplineObj(curve: curveChordal, line: lineChordal));

    for (int i = 0; i < splineObjs.length; i++) {
      wrapper.add(splineObjs[i].line);
      // 只在设计路径和运行路径动作时才展示
      splineObjs[i].line.visible = false;
    }
  }

  /// 更新线段
  void updateSplines(List<SplineObj> splineObjs, three.Vector3 tempPoint) {
    for (int i = 0; i < splineObjs.length; i++) {
      final position = splineObjs[i].line.geometry!.attributes["position"];
      for (int j = 0; j < ARC_SEGMENTS; j++) {
        double t = j / (ARC_SEGMENTS - 1);
        splineObjs[i].curve.getPoint(t, tempPoint);
        position.setXYZ(j, tempPoint.x, tempPoint.y, tempPoint.z);
      }
      // splineObjs[0].curve.getPoint(0.1, tempPoint);
      // print('---tempPoint: $tempPoint, t : 0.1');
      position.needsUpdate = true;
    }

    // final position = splineObjs[0].line.geometry!.attributes["position"];
    // for (int i = 0; i < ARC_SEGMENTS; i++) {
    //   double t = i / (ARC_SEGMENTS - 1);
    //   splineObjs[0].curve.getPoint(t, tempPoint);
    //   position.setXYZ(i, tempPoint.x, tempPoint.y, tempPoint.z);
    // }
  }

  void initMesh() {}

  addGltfAsset(name, type) async {
    three.GLTFLoader loader = three.GLTFLoader(
      flipY: true,
    ).setPath('assets/link_small/');
    final gltf = await loader.fromAsset(name);
    threeJs.scene.add(gltf!.scene);
    initGLTF(gltf, type);
    return gltf;
  }

  void initGLTF(gltf, type) {
    double oneDegree = math.pi / 180;

    if (type == 'zero') {
      gltf.scene.rotateX(math.pi / 2);
    } else if (type == 'one') {
      gltf.scene.rotateX(math.pi / 2);
      gltf.scene.rotateY(math.pi);
      gltf.scene.translateY(-0.0505);
    } else if (type == 'two') {
      gltf.scene.translateZ(0.105);
      gltf.scene.rotation.set(oneDegree * 0, oneDegree * -90, oneDegree * 90.0);
    } else if (type == 'three') {
      gltf.scene.rotation.set(
        math.pi / 180 * -90,
        math.pi / 180 * 90,
        math.pi / 180 * 0,
      );
      gltf.scene.translateY(-0.065);
    } else if (type == 'four') {
      gltf.scene.rotateZ(math.pi);
      gltf.scene.rotateY(math.pi / 2);
      gltf.scene.translateY(-0.065);
    } else if (type == 'five') {
      gltf.scene.rotateX(math.pi / 180 * 90);
      gltf.scene.rotateY(math.pi / 180 * 90);
      gltf.scene.translateY(-0.047);
    } else if (type == 'six') {
      gltf.scene.rotateX(math.pi / 180 * 90);
      // gltf.scene.translateY(0.002);
      gltf.scene.translateY(-0.022);
    }
  }

  void setCubitPose() {
    // toolPathCubit.setState( nodesSpline, );
    List<List<double>> tempPoseList = [];
    for (int i = 0; i < nodesHelpers.length; i++) {
      print("nodesHelpers matrix-- : ${nodesHelpers[i].matrix.storage}");
      tempPoseList.add(nodesHelpers[i].matrix.storage.toList());
    }
    // tempPoseList;

    toolPathCubit.setState(tempNodes: nodesSpline, tempPoses: tempPoseList);
  }
}

class BleMsgPositions {
  List<double> postions = List.filled(12, 0.0);
  BleMsgPositions(this.postions);
}

///  运行动作时的变量
class RunTimeWorkSpace {
  Motion? curMotion;
  List<Keyframe> keyframeList;

  /// 用来记录当前运行到第几帧关键帧
  int keyframeCursor;
  Keyframe? curKeyframe;
  Keyframe? preKeyframe;
  int len;
  double elapsedTime;
  List<double> deltaDeg;
  double deltaTime;
  List<double> controlPoints;
  //最终需要的位置和速度信息
  List<double> result;
  double preRatio;

  /// 重复次数 存在0.5次的计算，所以用double
  double repeatCount;

  /// 缓存帧 用来重复执行帧时用的。存储的是curKeyframe的贝塞尔曲线信息和执行时间。还有是上一帧的位置信息。
  /// 这么做的原因是： 当前帧到上一帧的位置是合理的。
  /// 举个例子：A -> B帧 -> C帧 。A -> B 与 C -> B不同。 但 B->C 和 C->B 理论上不会出现物理问题（比如速度过快，时间不合理等）。
  Keyframe? cacheKeyframe;
  // 用来计算与上一帧的时间差，因为有可能并非严格等差时间。
  // double preElapsedTime;
  /// 由于发送指令太快，会造成指令积压，导致电机执行时间严重拉长，所以在此做合并帧操作，将四帧数合并成一帧
  List<List<double>> results;
  // 合并帧数量
  int windowSize;
  int curSize;

  RunTimeWorkSpace({
    required this.curMotion,
    this.keyframeList = const [],
    this.keyframeCursor = 0,
    this.curKeyframe,
    this.preKeyframe,
    this.len = 0,
    this.elapsedTime = 0.0,
    this.deltaDeg = const [],
    this.deltaTime = 0,
    this.controlPoints = const [.2, .2, .5, .5],
    this.repeatCount = 0.0,
    this.cacheKeyframe,
    this.result = const [],
    this.preRatio = 0.0,
    this.results = const [],
    this.windowSize = 30,
    this.curSize = 0,
  }) {
    keyframeList = curMotion?.keyframes ?? const [];
    // curKeyframe =
    //     curMotion?.keyframes[1] ??
    //     Keyframe(name: '', timingFunction: '', time: 0, positions: []);
    // preKeyframe =
    //     curMotion?.keyframes[1] ??
    //     Keyframe(name: '', timingFunction: '', time: 0, positions: []);
    len = curMotion?.keyframes.length ?? 0;

    deltaDeg = List<double>.filled(6, 0.0);
    result = List<double>.filled(12, 0.0);
    results = List.filled(0, [], growable: true);
  }
}

/// 将缓动函数（如 '.2,.2,.5,.5'）转为 List<double> [.2,.2,.5,.5]
List<double> timingFuncToDoubleList(String? input) {
  // 1. 边界处理：空字符串直接返回匀速
  if (input == null || input.isEmpty) return [.2, .2, .5, .5];

  // 2. 按逗号拆分字符串 → 遍历处理每个子项
  return input.split(',').map((String item) {
    // 3. 去除子项前后空格（处理 '.2, .2, .5' 这种带空格的场景）
    String trimmedItem = item.trim();

    // 4. 尝试将字符串转为 double（处理无效数值）
    double? numValue = double.tryParse(trimmedItem);

    // 5. 无效数值返回 0.0（也可根据业务需求返回 null 再过滤）
    return numValue ?? 0.0;
  }).toList();
}

/// 合并帧，将多个帧合并起来，并发送给单片机
void combinPostion(List<List<double>> positionArr, BleCubit bleCubit) {
  // List<double> result = List.filled(12, 0.0, growable: false);
  // print('combinPostion: ${positionArr.toString()}');

  // /// 位置只取最后一帧
  // for (int i = 0; i < positionArr.length; i++) {
  //   for (int j = 0; j < positionArr[i].length; j++) {
  //     if (j % 2 == 0) {
  //       // i是位置
  //       // 最后一个数组时候，直接将位置赋值给result
  //       if (i == positionArr.length - 1) {
  //         result[j] = positionArr[i][j];
  //       }
  //     } else {
  //       // i + 1是速度
  //       /// 平均速度就是 所有速度的总和 / 个数, 设置最小转动速度，以免指令积压
  //       result[j] += (positionArr[i][j] / positionArr.length);
  //       // result[j] += positionArr[i][j] / positionArr.length;
  //       // result[j] = 2.0;
  //     }
  //   }
  // }
  // print('---合并帧$result');

  // bleCubit.sendMsg(result);

  // /// 返回结果帧
  // // return result;
}

vector_math.Matrix4 threeMat2mat(three.Matrix4 mat) {
  return vector_math.Matrix4.fromFloat64List(
    // Float64List.fromList(ikPoseCtrl.matrix.storage),
    Float64List.fromList(mat.storage),
  );
}

/// 姿态差值
three.Quaternion getOrientationAt(
  double t,
  List<three.Quaternion> nodeQuaternions,
) {
  // t 是 0.0 到 1.0 之间的值
  // 1. 确定当前时刻处于哪两个节点之间
  int numSegments = nodeQuaternions.length - 1;
  double segmentT = t * numSegments;
  int index = segmentT.floor(); // 起点索引
  double localT = segmentT - index; // 段内百分比 (0~1)

  if (index >= numSegments) return nodeQuaternions.last;

  // 2. 执行 Slerp（球面线性插值）
  final q1 = nodeQuaternions[index];
  final q2 = nodeQuaternions[index + 1];

  return q1.clone().slerp(q2, localT);
}
