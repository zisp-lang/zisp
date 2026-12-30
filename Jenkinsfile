// Runs in the home lab's Jenkins: ./test.sh and the torture build in their
// own pods running the zisp CI image built from docker/. When both pass,
// Jenkins reports the continuous-integration/jenkins/branch status, which
// starts .github/workflows/ci.yml on the same commit.

def buildPod = '''
  apiVersion: v1
  kind: Pod
  spec:
    containers:
      - name: ci
        image: harbor.home.gregdonald.com/zisp/ci:latest
        imagePullPolicy: Always
        command: ["sleep"]
        args: ["infinity"]
        resources:
          requests:
            cpu: "4"
            memory: 8Gi
          limits:
            cpu: "8"
            memory: 8Gi
'''

pipeline {
  agent none

  options {
    disableConcurrentBuilds(abortPrevious: true)
  }

  stages {
    stage('checks') {
      parallel {
        stage('test') {
          agent {
            kubernetes {
              defaultContainer 'ci'
              yaml buildPod
            }
          }
          options {
            timeout(time: 180, unit: 'MINUTES')
          }
          steps {
            sh './test.sh'
          }
          post {
            always {
              archiveArtifacts artifacts: 'coverage/test/coverage.json', allowEmptyArchive: true
            }
          }
        }
        stage('torture') {
          agent {
            kubernetes {
              defaultContainer 'ci'
              yaml buildPod
            }
          }
          options {
            timeout(time: 7, unit: 'DAYS')
          }
          steps {
            sh 'zig build tests -Dgc-torture=64 --summary all'
          }
        }
      }
    }
  }
}
