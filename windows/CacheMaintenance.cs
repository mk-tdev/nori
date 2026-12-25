using System;
using System.IO;
using System.Threading.Tasks;
using Microsoft.VisualBasic.FileIO;

namespace Nori.Windows
{
    public static class CacheMaintenance
    {
        public static Task RecycleAsync(string path, string profileRoot)
        {
            return Task.Run(() =>
            {
                string root = Path.GetFullPath(profileRoot).TrimEnd(Path.DirectorySeparatorChar);
                string target = Path.GetFullPath(path).TrimEnd(Path.DirectorySeparatorChar);
                if (!target.StartsWith(root + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase) ||
                    new DriveInfo(Path.GetPathRoot(target)).DriveType != DriveType.Fixed)
                    throw new IOException("Cache cleanup is limited to directories inside your local Windows profile.");

                for (DirectoryInfo step = new DirectoryInfo(target); step != null; step = step.Parent)
                {
                    if ((step.Attributes & FileAttributes.ReparsePoint) != 0)
                        throw new IOException("This location uses a link or junction. Open it for manual review.");
                }

                FileSystem.DeleteDirectory(target, UIOption.OnlyErrorDialogs, RecycleOption.SendToRecycleBin, UICancelOption.ThrowException);
            });
        }
    }
}
