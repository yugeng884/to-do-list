import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { cameraPicker, camera } from '@kit.CameraKit';

const TAG: string = '[TodoList][Photo]';

/**
 * 打开系统相册选一张图，复制到应用沙箱后返回可直接用于 Image 的 file:// 路径。
 * 返回空字符串表示用户取消或失败。
 */
export async function pickTaskBackground(context: common.UIAbilityContext): Promise<string> {
  try {
    const picker: photoAccessHelper.PhotoViewPicker = new photoAccessHelper.PhotoViewPicker();
    const options: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    options.maxSelectNumber = 1;

    const result: photoAccessHelper.PhotoSelectResult = await picker.select(options);
    if (result === null || result === undefined || result.photoUris.length === 0) {
      return '';
    }

    const srcUri: string = result.photoUris[0];
    const destPath: string = `${context.filesDir}/bg_${Date.now()}.jpg`;

    const srcFile: fs.File = fs.openSync(srcUri, fs.OpenMode.READ_ONLY);
    const destFile: fs.File = fs.openSync(destPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
    fs.copyFileSync(srcFile.fd, destFile.fd);
    fs.closeSync(srcFile);
    fs.closeSync(destFile);

    return `file://${destPath}`;
  } catch (e) {
    console.error(`${TAG} 选择图片失败: ${JSON.stringify(e)}`);
    return '';
  }
}

/**
 * 删除任务时清理沙箱里的背景图文件；不是 file:// 路径或删除失败都直接忽略。
 */
export function removeBgImage(uri: string): void {
  if (uri === '' || uri.indexOf('file://') !== 0) {
    return;
  }
  const path: string = uri.substring(7);
  try {
    fs.unlinkSync(path);
  } catch (e) {
    console.error(`${TAG} 删除背景图失败: ${JSON.stringify(e)}`);
  }
}
/**
 * 复制一份背景图（复制任务时用），返回新的 file:// 路径；失败返回空串。
 */
export function copyBgImage(uri: string): string {
  if (uri === '' || uri.indexOf('file://') !== 0) {
    return '';
  }
  const srcPath: string = uri.substring(7);
  const slash: number = srcPath.lastIndexOf('/');
  if (slash <= 0) {
    return '';
  }
  const dir: string = srcPath.substring(0, slash);
  const destPath: string = `${dir}/bg_copy_${Date.now()}.jpg`;
  try {
    const src: fs.File = fs.openSync(srcPath, fs.OpenMode.READ_ONLY);
    const dest: fs.File = fs.openSync(destPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
    fs.copyFileSync(src.fd, dest.fd);
    fs.closeSync(src);
    fs.closeSync(dest);
    return `file://${destPath}`;
  } catch (e) {
    console.error(`${TAG} 复制背景图失败: ${JSON.stringify(e)}`);
    return '';
  }
}
/**
 * 调起系统相机拍一张，复制到沙箱后返回 file:// 路径；取消或失败返回空串。
 */
export async function takePhoto(context: common.UIAbilityContext): Promise<string> {
  try {
    const profile: cameraPicker.PickerProfile = {
      cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK
    };
    const result: cameraPicker.PickerResult = await cameraPicker.pick(context,
      [cameraPicker.PickerMediaType.PHOTO], profile);
    if (result === null || result === undefined || result.resultCode !== 0 || result.resultUri.length === 0) {
      return '';
    }
    const srcUri: string = result.resultUri;
    const destPath: string = `${context.filesDir}/theme_${Date.now()}.jpg`;
    const srcFile: fs.File = fs.openSync(srcUri, fs.OpenMode.READ_ONLY);
    const destFile: fs.File = fs.openSync(destPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
    fs.copyFileSync(srcFile.fd, destFile.fd);
    fs.closeSync(srcFile);
    fs.closeSync(destFile);
    return `file://${destPath}`;
  } catch (e) {
    console.error(`${TAG} 拍照失败: ${JSON.stringify(e)}`);
    return '';
  }
}