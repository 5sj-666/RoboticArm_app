import 'dart:math' as math;
import 'package:vector_math/vector_math.dart';

class PieperRobotRNEA {
  // 1. MDH 参数表
  final List<Map<String, double>> mdhParams = [
    {'alpha': 0.0, 'a': 0.0, 'd': 0.0107}, // Link 1
    {'alpha': math.pi / 2, 'a': 0.0, 'd': 0.0}, // Link 2
    {'alpha': 0.0, 'a': 0.165, 'd': 0.0}, // Link 3
    {'alpha': -math.pi / 2, 'a': 0.0, 'd': 0.182}, // Link 4
    {'alpha': math.pi / 2, 'a': 0.0, 'd': 0.0}, // Link 5
    {'alpha': -math.pi / 2, 'a': 0.0, 'd': 0.108}, // Link 6
  ];

  // 2. SolidWorks 提取的物理参数 (质量、质心、惯性张量)
  // final List<double> masses = [0.457, 0.484, 0.456, 0.443, 0.453, 0.004];
  // final List<double> masses = [
  //   0.426,
  //   0.1305 + 0.325 + 0.006,
  //   0.111 + 0.0015,
  //   0.107,
  //   0.118, 
  //   0,
  // ];
  final List<double> masses = [
    0.110 + 0.316, // Link 1
    0.1305 + 0.316 + 0.006, // Link 2
    0.111 + 0.0015, // Link 3
    0.107, // Link 4
    0.118, // Link 5
    0.004, // Link 6
  ];

  final List<Vector3> coms = [
    Vector3(0.0, -0.035, -0.002), // Link 1[cite: 1]
    Vector3(0.137, 0.0, 0.088), // Link 2[cite: 2]
    // Vector3(0.0, 0.028, 0.002), // Link 3[cite: 3]
    Vector3(0.0, 0.004, 0.007),
    // Vector3(0.0, 0.034, -0.021), // Link 4[cite: 4]
    Vector3(0.0, 0.036, -0.074),
    // Vector3(0.0, -0.054, -0.002), // Link 5[cite: 5]
    Vector3(0.0, -0.024, -0.006),
    Vector3(0.0, 0.0, 0.088), // Link 6[cite: 6]
  ];

  // 使用 Matrix3.zero()..setDiagonal(...) 或 Matrix3.columns(...)
  final List<Matrix3> inertias = [
    // Matrix3.zero()
    //   ..setDiagonal(Vector3(0.001, 0.000, 0.001)), // Link 1[cite: 1]
    // Link 1[cite: 1]
    Matrix3.columns(
      // Link 2[cite: 2]
      Vector3(0.001, 0.0, 0.0),
      Vector3(0.0, 0.0, 0.0),
      Vector3(0.0, 0.0, 0.001),
    ),
    // Link 2[cite: 2]
    Matrix3.columns(
      Vector3(0.004, 0.0, 0.006),
      Vector3(0.0, 0.015, 0.0),
      Vector3(0.006, 0.0, 0.011),
    ),
    // Matrix3.zero()
    //   ..setDiagonal(Vector3(0.001, 0.000, 0.001)),
    // Link 3[cite: 3]
    Matrix3.columns(
      Vector3(0.0, 0.0, 0.0),
      Vector3(0.0, 0.0, 0.0),
      Vector3(0.0, 0.0, 0.0),
    ),
    // Matrix3.zero()
    //   ..setDiagonal(Vector3(0.002, 0.001, 0.001)),
    //// Link 4[cite: 4]
    Matrix3.columns(
      Vector3(0.001, 0.0, 0.000),
      Vector3(0.0, 0.001, 0.0),
      Vector3(0.0, 0.0, 0.0),
    ),
    // Matrix3.zero()
    //   ..setDiagonal(Vector3(0.002, 0.000, 0.002)),
    // Link 5[cite: 5]
    Matrix3.columns(
      Vector3(0.0, 0.0, 0.0),
      Vector3(0.0, 0.0, 0.0),
      Vector3(0.0, 0.0, 0.0),
    ),

    // Matrix3.zero()
    //   ..setDiagonal(Vector3(0.000, 0.000, 0.000)), // Link 6[cite: 6]
    Matrix3.columns(
      Vector3(0.0, 0.0, 0.0),
      Vector3(0.0, 0.0, 0.0),
      Vector3(0.0, 0.0, 0.0),
    ),
  ];

  final Vector3 gravity = Vector3(0.0, 0.0, -9.81);

  Matrix4 getTransformMatrix(double alpha, double a, double d, double theta) {
    Matrix4 T = Matrix4.identity();
    T.rotateX(alpha);
    T.translate(a, 0.0, 0.0);
    T.rotateZ(theta);
    T.translate(0.0, 0.0, d);
    return T;
  }

  List<double> computeDynamics(
    List<double> q,
    List<double> dq,
    List<double> ddq,
  ) {
    int n = 6;
    List<Vector3> omega = List.generate(n + 1, (_) => Vector3.zero());
    List<Vector3> domega = List.generate(n + 1, (_) => Vector3.zero());
    List<Vector3> dv = List.generate(n + 1, (_) => Vector3.zero());
    List<Vector3> dvc = List.generate(n + 1, (_) => Vector3.zero());

    dv[0] = gravity * -1.0;

    for (int i = 0; i < n; i++) {
      var p = mdhParams[i];
      Matrix4 T = getTransformMatrix(p['alpha']!, p['a']!, p['d']!, q[i]);

      Matrix3 riIm1 = T.getRotation();
      Matrix3 rIm1i = riIm1.clone();
      rIm1i.transpose();

      Vector3 Pi = Vector3(T.storage[12], T.storage[13], T.storage[14]);
      Vector3 z0 = Vector3(0, 0, 1);

      omega[i + 1] = rIm1i * omega[i] + z0 * dq[i];
      domega[i + 1] =
          rIm1i * domega[i] +
          (rIm1i * omega[i]).cross(z0 * dq[i]) +
          z0 * ddq[i];

      Vector3 term1 = domega[i].cross(Pi);
      Vector3 term2 = omega[i].cross(omega[i].cross(Pi));
      dv[i + 1] = rIm1i * (dv[i] + term1 + term2);

      Vector3 rc = coms[i];
      dvc[i + 1] =
          domega[i + 1].cross(rc) +
          omega[i + 1].cross(omega[i + 1].cross(rc)) +
          dv[i + 1];
    }

    List<Vector3> F = List.generate(n + 1, (_) => Vector3.zero());
    List<Vector3> N = List.generate(n + 1, (_) => Vector3.zero());
    List<double> tau = List.filled(n, 0.0);

    Vector3 fExt = Vector3.zero();
    Vector3 nExt = Vector3.zero();

    for (int i = n; i >= 1; i--) {
      double m = masses[i - 1];
      Vector3 rc = coms[i - 1];
      Matrix3 I = inertias[i - 1];

      Vector3 fNet = dvc[i] * m;
      Vector3 nNet = I * domega[i] + omega[i].cross(I * omega[i]);

      if (i == n) {
        F[i] = fNet + fExt;
        N[i] = nNet + nExt + rc.cross(fNet);
      } else {
        var pNext = mdhParams[i];
        Matrix4 tNext = getTransformMatrix(
          pNext['alpha']!,
          pNext['a']!,
          pNext['d']!,
          q[i],
        );
        Matrix3 riIp1 = tNext.getRotation();
        Vector3 piIp1 = Vector3(
          tNext.storage[12],
          tNext.storage[13],
          tNext.storage[14],
        );

        F[i] = fNet + riIp1 * F[i + 1];
        N[i] =
            nNet +
            riIp1 * N[i + 1] +
            rc.cross(fNet) +
            piIp1.cross(riIp1 * F[i + 1]);
      }

      tau[i - 1] = N[i].dot(Vector3(0, 0, 1));
    }

    return tau;
  }
}

// import 'dart:math' as math;
// import 'package:vector_math/vector_math.dart';

// class PieperRobotRNEA {
//   // 1. MDH 参数表
//   final List<Map<String, double>> mdhParams = [
//     {'alpha': 0.0, 'a': 0.0, 'd': 0.0107}, // Link 1
//     {'alpha': math.pi / 2, 'a': 0.0, 'd': 0.0}, // Link 2
//     {'alpha': 0.0, 'a': 0.165, 'd': 0.0}, // Link 3
//     {'alpha': -math.pi / 2, 'a': 0.0, 'd': 0.182}, // Link 4
//     {'alpha': math.pi / 2, 'a': 0.0, 'd': 0.0}, // Link 5
//     {'alpha': -math.pi / 2, 'a': 0.0, 'd': 0.108}, // Link 6
//   ];

//   // 2. 更新后的各连杆质量
//   final List<double> masses = [
//     0.426,
//     0.1305 + 0.316 + 0.006, // Link 2
//     0.111 + 0.0015, // Link 3
//     0.107, // Link 4
//     0.118, // Link 5
//     0.004, // Link 6
//   ];

//   // 3. 质心位置
//   final List<Vector3> coms = [
//     Vector3(0.0, -0.035, -0.002), // Link 1[cite: 1]
//     Vector3(0.137, 0.0, 0.088), // Link 2[cite: 2]
//     // Vector3(0.0, 0.028, 0.002), // Link 3[cite: 3]
//     Vector3(0.0, 0.004, 0.007),
//     // Vector3(0.0, 0.034, -0.021), // Link 4[cite: 4]
//     Vector3(0.0, 0.036, -0.074),
//     // Vector3(0.0, -0.054, -0.002), // Link 5[cite: 5]
//     Vector3(0.0, -0.024, -0.006),
//     Vector3(0.0, 0.0, 0.088), // Link 6[cite: 6]
//   ];

//   // 4. 惯性张量
//   final List<Matrix3> inertias = [
//     Matrix3.zero()
//       ..setDiagonal(Vector3(0.001, 0.000, 0.001)), // Link 1[cite: 1]
//     Matrix3.columns(
//       // Link 2[cite: 2]
//       Vector3(0.004, 0.0, 0.006),
//       Vector3(0.0, 0.015, 0.0),
//       Vector3(0.006, 0.0, 0.011),
//     ),
//     Matrix3.zero()
//       ..setDiagonal(Vector3(0.001, 0.000, 0.001)), // Link 3[cite: 3]
//     Matrix3.zero()
//       ..setDiagonal(Vector3(0.002, 0.001, 0.001)), // Link 4[cite: 4]
//     Matrix3.zero()
//       ..setDiagonal(Vector3(0.002, 0.000, 0.002)), // Link 5[cite: 5]
//     Matrix3.zero()
//       ..setDiagonal(Vector3(0.000, 0.000, 0.000)), // Link 6[cite: 6]
//   ];

//   final Vector3 gravity = Vector3(0.0, 0.0, -9.81);

//   /// 计算 MDH 相邻坐标系齐次变换矩阵
//   Matrix4 getTransformMatrix(double alpha, double a, double d, double theta) {
//     Matrix4 T = Matrix4.identity();
//     T.rotateX(alpha);
//     T.translate(a, 0.0, 0.0);
//     T.rotateZ(theta);
//     T.translate(0.0, 0.0, d);
//     return T;
//   }

//   /// 鲁棒的迭代牛顿-欧拉动力学（RNEA）计算函数
//   List<double> computeDynamics(
//     List<double> q,
//     List<double> dq,
//     List<double> ddq,
//   ) {
//     int n = 6;
//     List<Vector3> omega = List.generate(n + 1, (_) => Vector3.zero());
//     List<Vector3> domega = List.generate(n + 1, (_) => Vector3.zero());
//     List<Vector3> dv = List.generate(n + 1, (_) => Vector3.zero());
//     List<Vector3> dvc = List.generate(n + 1, (_) => Vector3.zero());

//     // 初始化基座加速度（引入重力项）
//     dv[0] = gravity * -1.0;

//     // 用于缓存各连杆的变换矩阵
//     List<Matrix4> tList = [];

//     // --- 前向递推 (Forward Recursion: 1 -> n) ---
//     for (int i = 0; i < n; i++) {
//       var p = mdhParams[i];
//       Matrix4 T = getTransformMatrix(p['alpha']!, p['a']!, p['d']!, q[i]);
//       tList.add(T);

//       // 使用 vector_math 原生自带的安全方法提取旋转与平移
//       Matrix3 riIm1 = T.getRotation(); // ${}^{i-1}R_i$
//       Matrix3 rIm1i = riIm1.clone();
//       rIm1i.transpose(); // ${}^iR_{i-1}$
//       Vector3 Pi = T.getTranslation(); // ${}^{i-1}P_i$

//       Vector3 z0 = Vector3(0, 0, 1);

//       // 1. 角速度递推
//       omega[i + 1] = rIm1i * omega[i] + z0 * dq[i];

//       // 2. 角加速度递推
//       domega[i + 1] =
//           rIm1i * domega[i] +
//           (rIm1i * omega[i]).cross(z0 * dq[i]) +
//           z0 * ddq[i];

//       // 3. 原点线性加速度递推
//       Vector3 term1 = domega[i].cross(Pi);
//       Vector3 term2 = omega[i].cross(omega[i].cross(Pi));
//       dv[i + 1] = rIm1i * (dv[i] + term1 + term2);

//       // 4. 质心线性加速度递推
//       Vector3 rc = coms[i];
//       dvc[i + 1] =
//           domega[i + 1].cross(rc) +
//           omega[i + 1].cross(omega[i + 1].cross(rc)) +
//           dv[i + 1];
//     }

//     // --- 后向递推 (Backward Recursion: n -> 1) ---
//     List<Vector3> F = List.generate(n + 1, (_) => Vector3.zero());
//     List<Vector3> N = List.generate(n + 1, (_) => Vector3.zero());
//     List<double> tau = List.filled(n, 0.0);

//     Vector3 fExt = Vector3.zero(); // 末端外力
//     Vector3 nExt = Vector3.zero(); // 末端外力矩

//     for (int i = n; i >= 1; i--) {
//       double m = masses[i - 1];
//       Vector3 rc = coms[i - 1];
//       Matrix3 I = inertias[i - 1];

//       // 连杆惯性力与力矩
//       Vector3 fNet = dvc[i] * m;
//       Vector3 nNet = I * domega[i] + omega[i].cross(I * omega[i]);

//       if (i == n) {
//         F[i] = fNet + fExt;
//         N[i] = nNet + nExt + rc.cross(fNet);
//       } else {
//         Matrix4 tNext = tList[i]; // 第 i+1 个连杆的变换矩阵
//         Matrix3 riIp1 = tNext.getRotation();
//         Vector3 piIp1 = tNext.getTranslation();

//         F[i] = fNet + riIp1 * F[i + 1];
//         N[i] =
//             nNet +
//             riIp1 * N[i + 1] +
//             rc.cross(fNet) +
//             piIp1.cross(riIp1 * F[i + 1]);
//       }

//       // 将力矩变换并平移回关节 i (frame i-1)
//       Matrix4 tCurr = tList[i - 1]; // 第 i 个连杆的变换矩阵
//       Matrix3 ri_im1 = tCurr.getRotation();
//       Vector3 pi_im1 = tCurr.getTranslation();

//       Vector3 nJointI = ri_im1 * N[i] + pi_im1.cross(ri_im1 * F[i]);

//       // 投影到关节 i 的旋转轴 (Z轴)
//       tau[i - 1] = nJointI.dot(Vector3(0, 0, 1));
//     }

//     return tau;
//   }
// }
